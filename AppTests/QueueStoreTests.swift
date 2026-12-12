import AppKit
import Core
import Foundation
import Testing

@testable import Tower

private struct StubTokenProvider: GitHubTokenProvider {
  var result: Result<String, SourceFailure>
  func token() async throws(SourceFailure) -> String { try result.get() }
}

// The test changes the code only between refreshes, so no lock is needed.
private final class StatusCodeBox: @unchecked Sendable {
  var value = 200
}

private let jiraSettings = JiraSettings(
  siteURL: URL(string: "https://acme.atlassian.net")!, email: "me@acme.dev", apiToken: "jira-token")
private let circleciSettings = CircleCISettings(apiToken: "circle-token", projectSlugs: ["gh/acme/app-web"])

private func temporaryDirectory() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("tower-store-\(UUID().uuidString)")
}

// Hosted tests run inside Tower.app, so each store gets its own defaults suite, not the owner's settings.
private func temporaryDefaults(suiteName: String = "tower-store-\(UUID().uuidString)") -> UserDefaults {
  UserDefaults(suiteName: suiteName)!
}

// Answers each source by host, so one stub serves the whole refresh.
private func routingTransport(github: Int = 200, jira: Int = 200, circleci: Int = 200) throws -> StubTransport {
  let jiraData = try fixture("jira-search.json")
  return StubTransport { request in
    switch request.url?.host() {
    case "api.github.com": (try githubFixture(answering: request), github)
    case "acme.atlassian.net": (jiraData, jira)
    default: (Data(#"{"items":[]}"#.utf8), circleci)
    }
  }
}

@MainActor private func makeStore(
  token: Result<String, SourceFailure> = .success("gh-token"),
  transport: StubTransport,
  cacheDirectory: URL = temporaryDirectory(),
  jira: JiraSettings? = jiraSettings,
  circleci: CircleCISettings? = circleciSettings,
  githubOrganizations: [String] = [],
  defaults: UserDefaults = temporaryDefaults(),
  undoDuration: Duration = .seconds(5)
) -> QueueStore {
  QueueStore(
    tokenProvider: StubTokenProvider(result: token), transport: transport, cacheDirectory: cacheDirectory,
    loadJiraSettings: { jira }, loadCircleCISettings: { circleci },
    loadGitHubOrganizations: { githubOrganizations }, defaults: defaults, undoDuration: undoDuration)
}

@MainActor struct QueueStoreRefreshTests {
  @Test func successfulRefreshMarksEverySourceOkAndFillsSections() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    #expect(store.githubStatus == .ok)
    #expect(store.jiraStatus == .ok)
    #expect(store.circleciStatus == .ok)
    #expect(store.githubSnapshot?.viewerLogin == "octo-me")
    #expect(store.jiraTickets?.map(\.key) == ["PROJ-1432", "PROJ-1440"])
    #expect(store.pipelines == [])
    #expect(store.githubFetchedAt != nil)
    #expect(store.jiraFetchedAt != nil)
    #expect(store.circleciFetchedAt != nil)
    #expect(!store.sections.isEmpty)
    #expect(store.menuBarState == MenuBarState(sections: store.sections))
    #expect(!store.isRefreshing)
    #expect(!store.hasAuthenticationFailure)
  }

  @Test func successfulRefreshWritesTheCache() async throws {
    let cacheDirectory = temporaryDirectory()
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory)
    await store.refresh()
    let cache = SourceCache(directory: cacheDirectory)
    #expect(cache.load(GitHubSnapshot.self, name: "github")?.value == store.githubSnapshot)
    #expect(cache.load([JiraTicket].self, name: "jira")?.value == store.jiraTickets)
    #expect(cache.load([Pipeline].self, name: "circleci")?.value == [])
  }

  @Test func rejectedCredentialsMarkEachSourceAsAuthenticationFailure() async throws {
    let store = makeStore(
      token: .failure(.authentication), transport: try routingTransport(jira: 401, circleci: 403))
    await store.refresh()
    #expect(store.githubStatus == .failed(.authentication))
    #expect(store.jiraStatus == .failed(.authentication))
    #expect(store.circleciStatus == .failed(.authentication))
    #expect(store.hasAuthenticationFailure)
  }

  @Test func failedRefreshKeepsTheLastData() async throws {
    let jiraStatusCode = StatusCodeBox()
    let githubData = try fixture("github-search.json")
    let jiraData = try fixture("jira-search.json")
    let transport = StubTransport { request in
      request.url?.host() == "api.github.com" ? (githubData, 200) : (jiraData, jiraStatusCode.value)
    }
    let store = makeStore(transport: transport, circleci: nil)
    await store.refresh()
    let firstFetchedAt = store.jiraFetchedAt
    jiraStatusCode.value = 500
    await store.refresh()
    #expect(store.jiraStatus == .failed(.unexpected("HTTP 500")))
    #expect(store.jiraTickets?.count == 2)
    #expect(store.jiraFetchedAt == firstFetchedAt)
  }

  @Test func missingSettingsClearJiraAndCircleCIData() async throws {
    let cacheDirectory = temporaryDirectory()
    let configuredStore = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory)
    await configuredStore.refresh()
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, jira: nil, circleci: nil)
    store.loadCache()
    #expect(store.jiraTickets == nil)
    await store.refresh()
    #expect(store.jiraStatus == .failed(.notConfigured))
    #expect(store.circleciStatus == .failed(.notConfigured))
    #expect(store.jiraTickets == nil)
    #expect(store.pipelines == nil)
    #expect(store.circleciFetchedAt == nil)
  }

  @Test func loadCacheSkipsJiraCacheWithoutJiraSettings() throws {
    let cacheDirectory = temporaryDirectory()
    let cachedTicket = JiraTicket(
      key: "PROJ-1", summary: "Old ticket", statusName: "In Progress", updatedAt: Date(),
      url: URL(string: "https://acme.atlassian.net/browse/PROJ-1")!)
    try SourceCache(directory: cacheDirectory).save(Cached(value: [cachedTicket], fetchedAt: Date()), name: "jira")
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, jira: nil)
    store.loadCache()
    #expect(store.jiraTickets == nil)
    #expect(store.jiraFetchedAt == nil)
  }

  @Test func refreshWithoutJiraSettingsDeletesJiraCache() async throws {
    let cacheDirectory = temporaryDirectory()
    var currentJiraSettings: JiraSettings? = jiraSettings
    let store = QueueStore(
      tokenProvider: StubTokenProvider(result: .success("gh-token")), transport: try routingTransport(),
      cacheDirectory: cacheDirectory, loadJiraSettings: { currentJiraSettings }, loadCircleCISettings: { circleciSettings },
      loadGitHubOrganizations: { [] }, defaults: temporaryDefaults())
    await store.refresh()
    let jiraCacheFile = cacheDirectory.appendingPathComponent("jira.json")
    #expect(FileManager.default.fileExists(atPath: jiraCacheFile.path()))
    #expect(store.jiraFetchedAt != nil)
    currentJiraSettings = nil
    await store.refresh()
    #expect(!FileManager.default.fileExists(atPath: jiraCacheFile.path()))
    #expect(store.jiraTickets == nil)
    #expect(store.jiraFetchedAt == nil)
  }
}

// Answers GitHub with the given responder and every other source with an empty success.
private func githubTransport(_ respond: @escaping @Sendable (URLRequest) throws -> (Data, Int)) throws -> StubTransport {
  let jiraData = try fixture("jira-search.json")
  return StubTransport { request in
    switch request.url?.host() {
    case "api.github.com": try respond(request)
    case "acme.atlassian.net": (jiraData, 200)
    default: (Data(#"{"items":[]}"#.utf8), 200)
    }
  }
}

private func githubVariables(in request: URLRequest) throws -> [String: Any] {
  let payload = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
  return try #require(payload?["variables"] as? [String: Any])
}

private func isCombinedGitHubRequest(_ request: URLRequest) throws -> Bool {
  let variables = try githubVariables(in: request)
  return variables["requestedQuery"] != nil && variables["authoredQuery"] != nil
}

// The fixture as a first authored page that points to a second one.
private func githubFirstPage() throws -> Data {
  var response = try #require(try JSONSerialization.jsonObject(with: fixture("github-search.json")) as? [String: Any])
  var data = try #require(response["data"] as? [String: Any])
  var authored = try #require(data["authored"] as? [String: Any])
  authored["pageInfo"] = ["hasNextPage": true, "endCursor": "cursor-1"]
  data["authored"] = authored
  response["data"] = data
  return try JSONSerialization.data(withJSONObject: response)
}

@MainActor struct QueueStoreGitHubRequestCountTests {
  private func githubRequests(in transport: StubTransport) -> [URLRequest] {
    transport.requests.filter { $0.url?.host() == "api.github.com" }
  }

  @Test func typicalRefreshSendsOneGitHubRequest() async throws {
    let transport = try routingTransport()
    let store = makeStore(transport: transport)
    await store.refresh()
    #expect(store.githubStatus == .ok)
    let requests = githubRequests(in: transport)
    #expect(requests.count == 1)
    #expect(try isCombinedGitHubRequest(try #require(requests.first)))
  }

  @Test func pagedRefreshSendsOneRequestForEachLaterPage() async throws {
    let firstPage = try githubFirstPage()
    let lastPage = try fixture("github-search.json")
    let transport = try githubTransport { request in
      ((try githubVariables(in: request))["cursor"] as? String == "cursor-1" ? lastPage : firstPage, 200)
    }
    let store = makeStore(transport: transport)
    await store.refresh()
    #expect(store.githubStatus == .ok)
    let requests = githubRequests(in: transport)
    #expect(requests.count == 2)
    #expect(try isCombinedGitHubRequest(requests[0]))
    #expect(try githubVariables(in: requests[1])["requestedQuery"] == nil)
  }

  @Test func combinedBadGatewayFallsBackToTheSplitRequests() async throws {
    let fixtureData = try fixture("github-search.json")
    let transport = try githubTransport { request in
      try isCombinedGitHubRequest(request) ? (Data(), 502) : (fixtureData, 200)
    }
    let store = makeStore(transport: transport)
    await store.refresh()
    #expect(store.githubStatus == .ok)
    #expect(store.githubSnapshot?.viewerLogin == "octo-me")
    #expect(githubRequests(in: transport).count == 3)
  }

  @Test func laterPageFailureFailsTheRefreshWithoutFallback() async throws {
    let firstPage = try githubFirstPage()
    let transport = try githubTransport { request in
      (try githubVariables(in: request))["cursor"] as? String == "cursor-1" ? (Data(), 502) : (firstPage, 200)
    }
    let store = makeStore(transport: transport)
    await store.refresh()
    #expect(store.githubStatus == .failed(.unexpected("HTTP 502")))
    #expect(store.githubSnapshot == nil)
    // The combined request, then the second page and its one retry.
    #expect(githubRequests(in: transport).count == 3)
  }
}

private let failedPipeline = Pipeline(
  id: "pipeline-6000", projectSlug: "gh/acme/app-web", number: 6000, ref: "main", refIsTag: false,
  triggerType: "webhook", hasPullRequest: false, createdAt: Date(), state: .failed,
  url: URL(string: "https://app.circleci.com/pipelines/github/acme/app-web/6000")!, newestWorkflowId: "workflow-1")

// A cache that holds only the failed pipeline, so loadCache shows one Fix row without a network call.
private func cacheDirectoryWithFailedPipeline() throws -> URL {
  let cacheDirectory = temporaryDirectory()
  try SourceCache(directory: cacheDirectory).save(Cached(value: [failedPipeline], fetchedAt: Date()), name: "circleci")
  return cacheDirectory
}

@MainActor struct QueueStoreDismissTests {
  @Test func dismissHidesTheFailedPipelineAndKeepsItForTheNextLaunch() throws {
    let cacheDirectory = try cacheDirectoryWithFailedPipeline()
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    store.loadCache()
    let fixItem = try #require(store.sections.first { $0.kind == .fix }?.items.first)
    store.dismiss(fixItem)
    #expect(store.sections.isEmpty)
    #expect(store.menuBarState == .normal)

    let relaunchedStore = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    relaunchedStore.loadCache()
    #expect(relaunchedStore.sections.isEmpty)
  }

  @Test func successfulRefreshDropsDismissalsOfPipelinesNoLongerReturned() async throws {
    let cacheDirectory = try cacheDirectoryWithFailedPipeline()
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    store.loadCache()
    store.dismiss(try #require(store.sections.first?.items.first))
    #expect(store.dismissedPipelines == [failedPipeline.dismissal])
    await store.refresh()
    #expect(store.dismissedPipelines.isEmpty)
  }

  @Test func failedRefreshKeepsDismissals() async throws {
    let cacheDirectory = try cacheDirectoryWithFailedPipeline()
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(
      transport: try routingTransport(circleci: 500), cacheDirectory: cacheDirectory, defaults: defaults)
    store.loadCache()
    store.dismiss(try #require(store.sections.first?.items.first))
    await store.refresh()
    #expect(store.circleciStatus == .failed(.unexpected("HTTP 500")))
    #expect(store.dismissedPipelines == [failedPipeline.dismissal])
  }
}

// After a refresh with the GitHub fixture, Review holds one direct request and one Dependabot group with one PR.
@MainActor private func reviewItems(_ store: QueueStore) -> [QueueItem] {
  store.sections.first { $0.kind == .review }?.items ?? []
}

@MainActor private func directReviewItem(_ store: QueueStore) throws -> QueueItem {
  try #require(reviewItems(store).first { $0.children.isEmpty })
}

@MainActor struct QueueStoreReviewDismissTests {
  @Test func dismissHidesTheReviewRequestAndKeepsItForTheNextLaunch() async throws {
    let cacheDirectory = temporaryDirectory()
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    await store.refresh()
    let reviewItem = try directReviewItem(store)
    store.dismiss(reviewItem)
    #expect(!reviewItems(store).contains { $0.id == reviewItem.id })
    #expect(store.dismissedPullRequests.count == 1)
    #expect(store.lastDismissal?.title == reviewItem.title)
    #expect(store.lastDismissal?.dismissal == reviewItem.dismissal)

    let relaunchedStore = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    relaunchedStore.loadCache()
    #expect(relaunchedStore.dismissedPullRequests == store.dismissedPullRequests)
    // The bot group still shows, so the cache loaded and only the dismissed row is gone.
    #expect(reviewItems(relaunchedStore).contains { !$0.children.isEmpty })
    #expect(!reviewItems(relaunchedStore).contains { $0.id == reviewItem.id })
    #expect(relaunchedStore.lastDismissal == nil)
  }

  @Test func dismissingTheOnlyBotPullRequestRemovesItsGroup() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    let botGroup = try #require(reviewItems(store).first { !$0.children.isEmpty })
    store.dismiss(try #require(botGroup.children.first))
    #expect(!reviewItems(store).contains { $0.id == botGroup.id })
  }

  @Test func dismissIgnoresARowWithoutADismissal() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    let botGroup = try #require(reviewItems(store).first { !$0.children.isEmpty })
    store.dismiss(botGroup)
    #expect(reviewItems(store).contains { $0.id == botGroup.id })
    #expect(store.lastDismissal == nil)
  }

  @Test func undoBringsTheRowBackAndKeepsThatForTheNextLaunch() async throws {
    let cacheDirectory = temporaryDirectory()
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    await store.refresh()
    let reviewItem = try directReviewItem(store)
    store.dismiss(reviewItem)
    store.undoLastDismissal()
    #expect(reviewItems(store).contains { $0.id == reviewItem.id })
    #expect(store.dismissedPullRequests.isEmpty)
    #expect(store.lastDismissal == nil)

    let relaunchedStore = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    relaunchedStore.loadCache()
    #expect(reviewItems(relaunchedStore).contains { $0.id == reviewItem.id })
  }

  @Test func undoBringsBackADismissedPipeline() throws {
    let store = makeStore(transport: try routingTransport(), cacheDirectory: try cacheDirectoryWithFailedPipeline())
    store.loadCache()
    store.dismiss(try #require(store.sections.first?.items.first))
    #expect(store.sections.isEmpty)
    store.undoLastDismissal()
    #expect(store.sections.first?.items.first?.dismissal == .pipeline(failedPipeline.dismissal))
    #expect(store.dismissedPipelines.isEmpty)
  }

  @Test func undoTakesBackOnlyTheLastDismissal() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    let reviewItem = try directReviewItem(store)
    let botPullRequest = try #require(reviewItems(store).first { !$0.children.isEmpty }?.children.first)
    store.dismiss(reviewItem)
    store.dismiss(botPullRequest)
    store.undoLastDismissal()
    #expect(!reviewItems(store).contains { $0.id == reviewItem.id })
    #expect(reviewItems(store).contains { $0.children.contains { $0.id == botPullRequest.id } })
    store.undoLastDismissal()
    #expect(!reviewItems(store).contains { $0.id == reviewItem.id })
  }

  @Test func expireUndoClearsOnlyTheSameDismissal() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    store.dismiss(try directReviewItem(store))
    let firstUndo = try #require(store.lastDismissal)
    store.dismiss(try #require(reviewItems(store).first { !$0.children.isEmpty }?.children.first))
    let secondUndo = try #require(store.lastDismissal)
    store.expireUndo(firstUndo)
    #expect(store.lastDismissal == secondUndo)
    store.expireUndo(secondUndo)
    #expect(store.lastDismissal == nil)
  }

  @Test func undoExpiresAfterTheUndoDurationWithoutAnyView() async throws {
    let store = makeStore(transport: try routingTransport(), undoDuration: .milliseconds(50))
    await store.refresh()
    let reviewItem = try directReviewItem(store)
    let dismissedAt = Date()
    store.dismiss(reviewItem)
    let undoableDismissal = try #require(store.lastDismissal)
    #expect(abs(undoableDismissal.expiresAt.timeIntervalSince(dismissedAt) - 0.05) < 0.5)
    try await Task.sleep(for: .milliseconds(500))
    #expect(store.lastDismissal == nil)
    #expect(!reviewItems(store).contains { $0.id == reviewItem.id })
  }

  @Test func newerDismissalKeepsItsUndoWhenTheOlderDeadlinePasses() async throws {
    // Older deadline at 1 s, check at about 1.2 s, newer deadline at about 1.7 s: wide gaps for slow CI runners.
    let store = makeStore(transport: try routingTransport(), undoDuration: .seconds(1))
    await store.refresh()
    store.dismiss(try directReviewItem(store))
    try await Task.sleep(for: .milliseconds(700))
    store.dismiss(try #require(reviewItems(store).first { !$0.children.isEmpty }?.children.first))
    let newerUndo = try #require(store.lastDismissal)
    try await Task.sleep(for: .milliseconds(500))
    #expect(store.lastDismissal == newerUndo)
  }

  @Test func successfulRefreshDropsDismissalsOfPullRequestsNoLongerRequested() async throws {
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), defaults: defaults)
    await store.refresh()
    store.dismiss(try directReviewItem(store))
    let keptDismissals = store.dismissedPullRequests
    let gone = PullRequestDismissal(repository: "gone", number: 1, reviewRequestedAt: nil, headCommitId: nil)
    DismissalKeys.save(keptDismissals.union([gone]), key: DismissalKeys.dismissedPullRequests, defaults: defaults)

    let relaunchedStore = makeStore(transport: try routingTransport(), defaults: defaults)
    #expect(relaunchedStore.dismissedPullRequests == keptDismissals.union([gone]))
    await relaunchedStore.refresh()
    #expect(relaunchedStore.dismissedPullRequests == keptDismissals)
    #expect(DismissalKeys.load(DismissalKeys.dismissedPullRequests, defaults: defaults) == keptDismissals)
  }

  @Test func failedGitHubRefreshKeepsPullRequestDismissals() async throws {
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let gone = PullRequestDismissal(repository: "gone", number: 1, reviewRequestedAt: nil, headCommitId: nil)
    DismissalKeys.save([gone], key: DismissalKeys.dismissedPullRequests, defaults: defaults)
    let store = makeStore(transport: try routingTransport(github: 500), defaults: defaults)
    await store.refresh()
    #expect(store.githubStatus == .failed(.unexpected("HTTP 500")))
    #expect(store.dismissedPullRequests == [gone])
  }
}

@MainActor struct QueueStoreCacheTests {
  @Test func loadCacheRestoresEverySourceWithItsFetchTime() async throws {
    let cacheDirectory = temporaryDirectory()
    await makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory).refresh()
    let fetchedAt = try #require(SourceCache(directory: cacheDirectory).load([JiraTicket].self, name: "jira")?.fetchedAt)

    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory)
    store.loadCache()
    #expect(store.githubSnapshot?.viewerLogin == "octo-me")
    #expect(store.jiraTickets?.count == 2)
    #expect(store.pipelines == [])
    #expect(store.jiraFetchedAt == fetchedAt)
    #expect(store.githubFetchedAt == fetchedAt)
    #expect(store.circleciFetchedAt == fetchedAt)
    #expect(!store.sections.isEmpty)
    #expect(store.githubStatus == .idle)
  }

  @Test func loadCacheSkipsCircleCIWithoutSettings() async throws {
    let cacheDirectory = temporaryDirectory()
    await makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory).refresh()
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, circleci: nil)
    store.loadCache()
    #expect(store.pipelines == nil)
    #expect(store.circleciFetchedAt == nil)
  }

  @Test func emptyCacheLeavesTheStoreEmpty() throws {
    let store = makeStore(transport: try routingTransport())
    store.loadCache()
    #expect(store.githubSnapshot == nil)
    #expect(store.jiraTickets == nil)
    #expect(store.sections.isEmpty)
    #expect(store.todaySummary == nil)
  }
}

@MainActor struct QueueStoreSourceTests {
  @Test func panelSourcesListGitHubThenJiraThenCircleCI() async throws {
    let store = makeStore(transport: try routingTransport(), circleci: nil)
    await store.refresh()
    let sources = store.panelSources
    #expect(sources.map(\.staleLabel) == ["PRs", "Tickets", "Pipelines"])
    #expect(sources.map(\.status) == [.ok, .ok, .failed(.notConfigured)])
    #expect(sources.map(\.hasData) == [true, true, false])
    #expect(sources[0].fetchedAt == store.githubFetchedAt)
  }

  @Test func todaySummaryComesFromTheGitHubSnapshot() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    let snapshot = try #require(store.githubSnapshot)
    let summary = try #require(store.todaySummary)
    #expect(summary.reviews == snapshot.reviewsSubmittedToday)
    #expect(summary.merges == snapshot.mergedToday)
  }
}

// The stub transport answers on another thread, so wait in short steps instead of one yield.
@MainActor private func waitUntil(_ condition: () -> Bool) async throws {
  for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
}

@MainActor struct QueueStoreStartTests {
  @Test func startLoadsTheCacheAndRefreshes() async throws {
    let cacheDirectory = temporaryDirectory()
    await makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory).refresh()
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory)
    store.start()
    #expect(store.jiraTickets?.count == 2)
    try await waitUntil { store.jiraStatus != .idle }
    #expect(store.jiraStatus == .ok)
  }

  @Test func becomingActiveAfterAnAuthenticationFailureRefreshesAgain() async throws {
    let transport = try routingTransport(jira: 401)
    let store = makeStore(transport: transport, circleci: nil)
    store.start()
    try await waitUntil { store.jiraStatus != .idle && !store.isRefreshing }
    #expect(store.hasAuthenticationFailure)
    let requestCount = transport.requests.count
    store.start()
    NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    try await waitUntil { transport.requests.count > requestCount && !store.isRefreshing }
    #expect(transport.requests.count > requestCount)
  }
}

@MainActor struct QueueStoreBannerMessageTests {
  @Test func withoutDataTheBannerSaysHowToFixIt() async throws {
    let store = makeStore(token: .failure(.authentication), transport: try routingTransport(jira: 401, circleci: 401))
    await store.refresh()
    let now = Date()
    #expect(store.githubBannerMessage(now: now) == "Run gh auth login to show your PRs.")
    #expect(store.jiraBannerMessage(now: now) == "Check your Jira email and API token in Settings.")
    #expect(store.circleciBannerMessage(now: now) == "Check your CircleCI API token in Settings.")
  }

  @Test func withDataTheBannerGivesTheAgeAndTheCurrentSources() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    let fetchedAt = try #require(store.githubFetchedAt)
    let now = fetchedAt.addingTimeInterval(300)
    #expect(store.githubBannerMessage(now: now) == "Showing PRs from 5 min ago. Jira and CircleCI are current.")
    #expect(store.jiraBannerMessage(now: now) == "Showing tickets from 5 min ago. GitHub and CircleCI are current.")
    #expect(store.circleciBannerMessage(now: now) == "Showing pipelines from 5 min ago. GitHub and Jira are current.")
  }
}

@MainActor struct QueueStoreOrganizationFilterTests {
  private let baseQueries = [
    "authoredQuery": "is:pr is:open author:@me archived:false",
    "requestedQuery": "is:pr is:open review-requested:@me archived:false",
  ]

  private func githubSearchVariables(in transport: StubTransport) throws -> [[String: Any]] {
    try transport.requests.filter { $0.url?.host() == "api.github.com" }.map { githubRequest in
      let body = try #require(githubRequest.httpBody)
      let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
      return try #require(payload["variables"] as? [String: Any])
    }
  }

  private func searchVariables(organizations: [String]) async throws -> [String: String] {
    let transport = try routingTransport()
    let store = makeStore(transport: transport, githubOrganizations: organizations)
    await store.refresh()
    var merged: [String: String] = [:]
    for requestVariables in try githubSearchVariables(in: transport) {
      for (name, value) in requestVariables {
        guard let text = value as? String else { continue }
        merged[name] = text
      }
    }
    return merged
  }

  private let queryNames = ["authoredQuery", "requestedQuery", "reviewedQuery", "mergedQuery"]

  @Test func emptyListLeavesTheFourQueriesUnchanged() async throws {
    let variables = try await searchVariables(organizations: [])
    for name in queryNames { #expect(!variables[name]!.contains("org:")) }
    #expect(variables["authoredQuery"] == baseQueries["authoredQuery"])
    #expect(variables["requestedQuery"] == baseQueries["requestedQuery"])
    #expect(variables["reviewedQuery"]!.hasPrefix("is:pr reviewed-by:@me -author:@me updated:>="))
    #expect(variables["mergedQuery"]!.hasPrefix("is:pr author:@me merged:>="))
  }

  @Test func twoOwnersAddBothQualifiersToAllFourQueries() async throws {
    let unfilteredVariables = try await searchVariables(organizations: [])
    let variables = try await searchVariables(organizations: ["acme", "side-project"])
    for name in queryNames {
      #expect(variables[name] == unfilteredVariables[name]! + " org:acme org:side-project")
    }
  }

  @Test func eachRefreshReadsTheCurrentOrganizations() async throws {
    let transport = try routingTransport()
    var currentOrganizations = ["acme"]
    let store = QueueStore(
      tokenProvider: StubTokenProvider(result: .success("gh-token")), transport: transport,
      cacheDirectory: temporaryDirectory(), loadJiraSettings: { jiraSettings },
      loadCircleCISettings: { circleciSettings }, loadGitHubOrganizations: { currentOrganizations })
    await store.refresh()
    currentOrganizations = ["side-project"]
    await store.refresh()
    let requestVariables = try githubSearchVariables(in: transport)
    // Each refresh sends the summary and the first authored page in one request.
    try #require(requestVariables.count == 2)
    let firstRequested = try #require(requestVariables[0]["requestedQuery"] as? String)
    let firstAuthored = try #require(requestVariables[0]["authoredQuery"] as? String)
    let secondRequested = try #require(requestVariables[1]["requestedQuery"] as? String)
    let secondAuthored = try #require(requestVariables[1]["authoredQuery"] as? String)
    #expect(firstRequested.hasSuffix(" org:acme"))
    #expect(firstAuthored.hasSuffix(" org:acme"))
    #expect(secondRequested.hasSuffix(" org:side-project"))
    #expect(secondAuthored.hasSuffix(" org:side-project"))
  }

  @Test func blankPaddedAndInvalidLinesYieldOnlyTrimmedValidLogins() async throws {
    let variables = try await searchVariables(
      organizations: ["  acme  ", "", "   ", "bad owner", "evil:qualifier", "under_score", "Side-Project"])
    for name in queryNames {
      #expect(variables[name]!.hasSuffix(" org:acme org:Side-Project"))
      #expect(variables[name]!.components(separatedBy: "org:").count == 3)
    }
  }

  @Test func onlyInvalidOrBlankLinesLeaveTheQueriesUnchanged() async throws {
    let unfilteredVariables = try await searchVariables(organizations: [])
    let variables = try await searchVariables(organizations: ["", "  ", "not valid", "a/b"])
    #expect(variables == unfilteredVariables)
  }
}

@MainActor struct QueueStoreTeamAuthorFilterTests {
  // In the fixture, the only open web-core request is on a Dependabot PR. rui's PR #412 asks the viewer directly.
  @Test func teamFilterChangesTheReviewRowsAtOnceAndKeepsThemForTheNextLaunch() async throws {
    let cacheDirectory = temporaryDirectory()
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    await store.refresh()
    #expect(reviewItems(store).contains { !$0.children.isEmpty })

    store.teamAuthorLogins = ["acme/web-core": ["ana"]]
    #expect(reviewItems(store).map(\.id) == ["pr:ui-kit#412"])

    let relaunchedStore = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory, defaults: defaults)
    relaunchedStore.loadCache()
    #expect(relaunchedStore.teamAuthorLogins == ["acme/web-core": ["ana"]])
    #expect(reviewItems(relaunchedStore).map(\.id) == ["pr:ui-kit#412"])
  }

  @Test func filteredTeamStaysListedWithNoOpenRequest() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    #expect(store.filterableTeamSlugs == ["acme/web-core"])
    store.teamAuthorLogins = ["acme/platform": []]
    #expect(store.filterableTeamSlugs == ["acme/platform", "acme/web-core"])
  }

  @Test func teamFromACacheWithoutOrganizationsIsNotListed() async throws {
    let cacheDirectory = temporaryDirectory()
    let store = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory)
    await store.refresh()
    let cacheFile = cacheDirectory.appendingPathComponent("github.json")
    let cachedText = try String(contentsOf: cacheFile, encoding: .utf8)
    // JSONEncoder writes "/" as "\/".
    try cachedText.replacingOccurrences(of: #"acme\/web-core"#, with: "web-core")
      .write(to: cacheFile, atomically: true, encoding: .utf8)

    let relaunchedStore = makeStore(transport: try routingTransport(), cacheDirectory: cacheDirectory)
    relaunchedStore.loadCache()
    #expect(relaunchedStore.githubSnapshot?.reviewRequests.contains { $0.requestedTeamSlugs == ["web-core"] } == true)
    #expect(relaunchedStore.filterableTeamSlugs.isEmpty)
  }
}

@MainActor struct QueueStoreReviewRequestScopeTests {
  @Test func directOnlyHidesTeamRequestsAtOnceAndKeepsTheChoiceForTheNextLaunch() async throws {
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: try routingTransport(), defaults: defaults)
    await store.refresh()
    #expect(reviewItems(store).contains { !$0.children.isEmpty })

    store.reviewRequestScope = .directOnly
    #expect(reviewItems(store).map(\.id) == ["pr:ui-kit#412"])
    let relaunchedStore = makeStore(transport: try routingTransport(), defaults: defaults)
    #expect(relaunchedStore.reviewRequestScope == .directOnly)
  }

  @Test func demoModeDoesNotSaveTheScope() {
    let suiteName = "tower-store-\(UUID().uuidString)"
    let defaults = temporaryDefaults(suiteName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = makeStore(transport: StubTransport { _ in (Data(), 200) }, defaults: defaults)
    store.demoScenario = DemoScenario(name: .typical, now: .now)
    store.reviewRequestScope = .directOnly
    #expect(defaults.string(forKey: GitHubSettingsKeys.reviewRequestScope) == nil)
  }

  @Test func directOnlyRefreshAsksForRequestsThatNameTheViewer() async throws {
    let transport = try routingTransport()
    let store = makeStore(transport: transport)
    store.reviewRequestScope = .directOnly
    await store.refresh()
    let githubBodies = transport.requests.filter { $0.url?.host() == "api.github.com" }
      .map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
    #expect(githubBodies.contains { $0.contains("is:pr is:open user-review-requested:@me archived:false") })
  }

  @Test func directOnlyRefreshKeepsTheDismissalOfATeamRequest() async throws {
    let store = makeStore(transport: try routingTransport())
    await store.refresh()
    let botGroup = try #require(reviewItems(store).first { !$0.children.isEmpty })
    store.dismiss(try #require(botGroup.children.first))
    let dismissedPullRequests = store.dismissedPullRequests

    store.reviewRequestScope = .directOnly
    await store.refresh()
    #expect(store.dismissedPullRequests == dismissedPullRequests)
    store.reviewRequestScope = .directAndTeam
    await store.refresh()
    #expect(!reviewItems(store).contains { $0.id == botGroup.id })
  }
}
