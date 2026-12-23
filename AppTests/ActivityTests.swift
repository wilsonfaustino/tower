import AppKit
import Core
import Foundation
import Testing

@testable import Tower

private struct StubTokenProvider: GitHubTokenProvider {
  func token() async throws(SourceFailure) -> String { "gh-token" }
}

// Only the store reads the settings, on the main actor, and no test changes the status code mid-load, so no lock is needed.
private final class SourceAnswers: @unchecked Sendable {
  var githubStatusCode = 200
  var organizations: [String] = []
  var jira: JiraSettings? = jiraSettings
}

private let jiraSettings = JiraSettings(
  siteURL: URL(string: "https://acme.atlassian.net")!, email: "me@acme.dev", apiToken: "jira-token")

// GitHub answers every search with one merged and reviewed PR, and Jira with one done ticket.
private func activityTransport(_ answers: SourceAnswers) -> StubTransport {
  StubTransport { request in
    if request.url?.host() == "acme.atlassian.net" {
      let done = Date().addingTimeInterval(-3600).formatted(.iso8601).replacingOccurrences(of: "Z", with: ".000+0000")
      let page = #"{"isLast":true,"issues":[{"key":"ACME-7","fields":{"summary":"Ship it","status":{"name":"Done"},"updated":"\#(done)","statuscategorychangedate":"\#(done)"}}]}"#
      return (Data(page.utf8), 200)
    }
    guard answers.githubStatusCode == 200 else { return (Data(), answers.githubStatusCode) }
    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    if body.contains("viewer { login }") { return (Data(#"{"data":{"viewer":{"login":"me"}}}"#.utf8), 200) }
    let recent = Date().addingTimeInterval(-7200).formatted(.iso8601)
    // The title names the organization filter, so a test can tell which settings a snapshot came from.
    let title = body.contains("org:acme") ? "ACME-7 Ship it in acme" : "ACME-7 Ship it"
    let node = #"{"number":7,"title":"\#(title)","url":"https://github.com/acme/api/pull/7","repository":{"name":"api"},"createdAt":"\#(recent)","mergedAt":"\#(recent)","headRefName":"acme-7","reviews":{"pageInfo":{"hasPreviousPage":false},"nodes":[{"submittedAt":"\#(recent)"}]}}"#
    return (Data(#"{"data":{"search":{"pageInfo":{"hasNextPage":false},"nodes":[\#(node)]}}}"#.utf8), 200)
  }
}

@MainActor private func makeStore(
  _ answers: SourceAnswers, transport: StubTransport, jira: JiraSettings? = jiraSettings
) -> ActivityStore {
  ActivityStore(
    tokenProvider: StubTokenProvider(), transport: transport, loadJiraSettings: { jira },
    loadGitHubOrganizations: { answers.organizations })
}

// Answers after a short wait, so a test can cancel the caller while the request is in flight.
private struct SlowTransport: HTTPTransport {
  let inner: StubTransport

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    try await Task.sleep(for: .milliseconds(50))
    return try await inner.send(request)
  }
}

// Holds the requests it gates until the test opens it, and tells the test when one arrives.
private actor RequestGate {
  nonisolated let arrivals: AsyncStream<Void>
  private let arrival: AsyncStream<Void>.Continuation
  private var isOpen = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  init() { (arrivals, arrival) = AsyncStream.makeStream() }

  func pass() async {
    arrival.yield()
    if isOpen { return }
    await withCheckedContinuation { waiting.append($0) }
  }

  func open() {
    isOpen = true
    waiting.forEach { $0.resume() }
    waiting = []
  }

  nonisolated func firstArrival() async {
    var iterator = arrivals.makeAsyncIterator()
    _ = await iterator.next()
  }
}

// Sends each request through the gate that `gate` picks from the request and its body, if any.
private struct GatedTransport: HTTPTransport {
  let inner: StubTransport
  let gate: @Sendable (_ request: URLRequest, _ body: String) -> RequestGate?

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    if let gate = gate(request, String(decoding: request.httpBody ?? Data(), as: UTF8.self)) { await gate.pass() }
    return try await inner.send(request)
  }
}

private func isSearch(_ body: String) -> Bool { body.contains("searchQuery") }

@MainActor struct ActivityStoreTests {
  // A load that waits for the gated old load never ends, so the time limit fails the test instead of hanging it.
  @Test(.timeLimit(.minutes(1))) func newOrganizationsMidLoadLoadAgainAndTheOldResultIsDropped() async {
    let answers = SourceAnswers()
    answers.organizations = ["old"]
    let oldGate = RequestGate()
    let newGate = RequestGate()
    let transport = GatedTransport(inner: activityTransport(answers)) { _, body in
      guard isSearch(body) else { return nil }
      return body.contains("org:acme") ? newGate : oldGate
    }
    let store = ActivityStore(
      tokenProvider: StubTokenProvider(), transport: transport, loadJiraSettings: { jiraSettings },
      loadGitHubOrganizations: { answers.organizations })
    let oldLoad = Task { await store.load() }
    await oldGate.firstArrival()
    answers.organizations = ["acme"]
    let newLoad = Task { await store.load() }
    await newGate.firstArrival()
    await oldGate.open()
    await oldLoad.value
    #expect(store.snapshot == nil)
    #expect(store.isLoading)
    await newGate.open()
    await newLoad.value
    #expect(!store.isLoading)
    #expect(store.snapshot?.events.filter { $0.metric != .ticketsDone }.allSatisfy { $0.title == "ACME-7 Ship it in acme" } == true)
    #expect(store.snapshot?.events.isEmpty == false)
  }

  @Test(.timeLimit(.minutes(1))) func reopeningMidLoadWithTheSameSettingsWaitsForThatLoad() async {
    let answers = SourceAnswers()
    let gate = RequestGate()
    let transport = GatedTransport(inner: activityTransport(answers)) { _, body in isSearch(body) ? gate : nil }
    let store = ActivityStore(
      tokenProvider: StubTokenProvider(), transport: transport, loadJiraSettings: { jiraSettings },
      loadGitHubOrganizations: { [] })
    let firstLoad = Task { await store.load() }
    await gate.firstArrival()
    let secondLoad = Task { await store.load() }
    await gate.open()
    await firstLoad.value
    await secondLoad.value
    // One load: the viewer request, three searches and one Jira search.
    #expect(transport.inner.requests.count == 5)
    #expect(store.snapshot?.failures == [:])
  }

  @Test(.timeLimit(.minutes(1))) func removingJiraMidLoadShowsItAsNotSetUp() async {
    let answers = SourceAnswers()
    let jiraGate = RequestGate()
    let transport = GatedTransport(inner: activityTransport(answers)) { request, _ in
      request.url?.host() == "acme.atlassian.net" ? jiraGate : nil
    }
    let store = ActivityStore(
      tokenProvider: StubTokenProvider(), transport: transport, loadJiraSettings: { answers.jira },
      loadGitHubOrganizations: { [] })
    let oldLoad = Task { await store.load() }
    await jiraGate.firstArrival()
    answers.jira = nil
    await store.load()
    await jiraGate.open()
    await oldLoad.value
    #expect(store.snapshot?.failures == [.jira: .notConfigured])
    #expect(store.snapshot?.events.contains { $0.metric == .ticketsDone } == false)
  }

  // The old result must not stay on screen, or in Copy, while the new settings load.
  @Test(.timeLimit(.minutes(1))) func newOrganizationsHideTheLoadedResultUntilTheirOwnArrives() async {
    let answers = SourceAnswers()
    let newGate = RequestGate()
    let transport = GatedTransport(inner: activityTransport(answers)) { _, body in
      isSearch(body) && body.contains("org:acme") ? newGate : nil
    }
    let gatedStore = ActivityStore(
      tokenProvider: StubTokenProvider(), transport: transport, loadJiraSettings: { jiraSettings },
      loadGitHubOrganizations: { answers.organizations })
    await gatedStore.load()
    #expect(gatedStore.snapshot != nil)
    answers.organizations = ["acme"]
    let newLoad = Task { await gatedStore.load() }
    await newGate.firstArrival()
    #expect(gatedStore.snapshot == nil)
    await newGate.open()
    await newLoad.value
    #expect(gatedStore.snapshot?.events.contains { $0.title == "ACME-7 Ship it in acme" } == true)
  }

  // Closing the panel cancels the view's task. The load must still finish, or the cancel shows as a failed source.
  @Test func closingThePanelMidLoadDoesNotRecordAFailure() async {
    let answers = SourceAnswers()
    let store = ActivityStore(
      tokenProvider: StubTokenProvider(), transport: SlowTransport(inner: activityTransport(answers)),
      loadJiraSettings: { jiraSettings }, loadGitHubOrganizations: { [] })
    let viewTask = Task { await store.load() }
    try? await Task.sleep(for: .milliseconds(10))
    viewTask.cancel()
    await store.load()
    #expect(store.snapshot?.failures == [:])
    #expect(store.snapshot?.events.isEmpty == false)
  }

  @Test func loadReadsBothSourcesIntoOneSnapshot() async {
    let answers = SourceAnswers()
    let store = makeStore(answers, transport: activityTransport(answers))
    await store.load()
    let snapshot = store.snapshot
    #expect(snapshot?.failures == [:])
    #expect(Set(snapshot?.events.map(\.metric) ?? []) == [.merged, .opened, .reviewed, .ticketsDone])
    #expect(snapshot.map { recapText($0, period: .sevenDays, now: Date(), calendar: .current) }?.contains("• ACME-7 Ship it (api #7, ACME-7)") == true)
  }

  @Test func reopeningWithinFiveMinutesSendsNoRequest() async {
    let answers = SourceAnswers()
    let transport = activityTransport(answers)
    let store = makeStore(answers, transport: transport)
    let now = Date()
    await store.load(now: now)
    let requestCount = transport.requests.count
    await store.load(now: now.addingTimeInterval(4 * 60))
    #expect(transport.requests.count == requestCount)
    await store.load(now: now.addingTimeInterval(6 * 60))
    #expect(transport.requests.count == requestCount * 2)
  }

  @Test func newOrganizationFilterLoadsAgainAtOnce() async throws {
    let answers = SourceAnswers()
    let transport = activityTransport(answers)
    let store = makeStore(answers, transport: transport)
    await store.load()
    answers.organizations = ["acme"]
    await store.load()
    let lastSearch = String(decoding: try #require(transport.requests.last { $0.url?.host() == "api.github.com" }?.httpBody), as: UTF8.self)
    #expect(lastSearch.contains("org:acme"))
  }

  @Test func failedSourceKeepsTheOtherAndLoadsAgainOnTheNextOpen() async {
    let answers = SourceAnswers()
    answers.githubStatusCode = 401
    let transport = activityTransport(answers)
    let store = makeStore(answers, transport: transport)
    await store.load()
    #expect(store.snapshot?.failures == [.github: .authentication])
    #expect(store.snapshot?.events.map(\.metric) == [.ticketsDone])
    answers.githubStatusCode = 200
    await store.load()
    #expect(store.snapshot?.failures == [:])
  }

  @Test func jiraWithoutSettingsIsNotSetUp() async {
    let answers = SourceAnswers()
    let store = makeStore(answers, transport: activityTransport(answers), jira: nil)
    await store.load()
    #expect(store.snapshot?.failures == [.jira: .notConfigured])
  }

  @Test func demoSnapshotSendsNoRequest() async {
    let transport = StubTransport { _ in (Data(), 500) }
    let demo = DemoScenario(name: .typical, now: Date()).activity
    let store = ActivityStore(
      tokenProvider: StubTokenProvider(), transport: transport, loadJiraSettings: { nil },
      loadGitHubOrganizations: { [] }, demoSnapshot: demo)
    await store.load()
    #expect(store.snapshot == demo)
    #expect(transport.requests.isEmpty)
  }
}

struct ActivityPanelLogicTests {
  @Test(arguments: [PanelMode.activity, .recap, .recapImage, .highlights])
  func backMovesTowardTheQueue(mode: PanelMode) {
    #expect(mode.back.rawValue < mode.rawValue)
  }

  @Test func escapeClearsTheBucketBeforeLeavingActivity() {
    #expect(escapeOutcome(mode: .activity, bucketIndex: 3) == (.activity, nil))
    #expect(escapeOutcome(mode: .activity, bucketIndex: nil) == (.queue, nil))
    #expect(escapeOutcome(mode: .recap, bucketIndex: 3) == (.activity, 3))
  }

  @Test(arguments: [(0, 1, 2), (2, 1, 2), (3, 1, 3), (5, 2, 6), (14, 4, 16)])
  func chartScaleHasAboutFourLines(highestCount: Int, step: Int, top: Int) {
    #expect(activityChartScale(highestCount: highestCount) == (step, top))
  }

  @Test func countShowsADashWhenUnavailableAndAPlusWhenPartial() {
    #expect(activityCountText(nil, status: .unavailable(.network)) == "–")
    #expect(activityCountText(500, status: .partial) == "500+")
    #expect(activityCountText(3, status: .complete) == "3")
  }

  @Test func spokenCountSaysUnavailableOrAtLeast() {
    #expect(activitySpokenCount(nil, status: .unavailable(.network)) == "unavailable")
    #expect(activitySpokenCount(0, status: .unavailable(.network)) == "unavailable")
    #expect(activitySpokenCount(3, status: .partial) == "at least 3")
    #expect(activitySpokenCount(3, status: .complete) == "3")
  }

  @Test func emptyListClaimsNoneOnlyWhenComplete() {
    #expect(activityEmptyText(.merged, status: .complete) == "No PRs merged in this interval.")
    #expect(activityEmptyText(.ticketsDone, status: .partial) == "No tickets done found. Some results are missing.")
  }

  @Test func itemCountGetsAPlusWhenPartial() {
    #expect(activityItemCountText(1, status: .complete) == "1 item")
    #expect(activityItemCountText(3, status: .complete) == "3 items")
    #expect(activityItemCountText(1, status: .partial) == "1+ items")
  }

  @Test func copyPutsTheWholeRecapOnThePasteboard() {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("TowerTests-\(UUID().uuidString)"))
    pasteboard.setString("old", forType: .string)
    writeRecap("Dec 5–11 · My activity\n\nCompleted work\n• Ship it (api #7)", to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "Dec 5–11 · My activity\n\nCompleted work\n• Ship it (api #7)")
    pasteboard.releaseGlobally()
  }
}
