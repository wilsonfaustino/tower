import Core
import Foundation
import Observation

// Loads Activity only when the screen opens, so the queue refresh sends no extra request.
@MainActor @Observable final class ActivityStore {
  private struct LoadKey: Equatable {
    var organizations: [String]
    var jiraSettings: JiraSettings?
  }

  // A result this young is shown again when Activity opens, unless the settings changed.
  static let freshness: TimeInterval = 5 * 60

  // Always the result for `loadedKey`. Nil while new settings load, so the old result is never shown or copied.
  private(set) var snapshot: ActivitySnapshot?
  // The store owns the fetch, so closing the panel, which cancels the view's task, does not cancel it.
  private var loadTask: (key: LoadKey, task: Task<Void, Never>)?
  // A load writes its result only if no newer load started after it.
  private var generation = 0
  private var loadedAt: Date?
  private var loadedKey: LoadKey?

  private let tokenProvider: any GitHubTokenProvider
  private let transport: any HTTPTransport
  private let loadJiraSettings: () -> JiraSettings?
  private let loadGitHubOrganizations: () -> [String]
  // Demo mode shows this and makes no request.
  private let demoSnapshot: ActivitySnapshot?

  init(
    tokenProvider: any GitHubTokenProvider, transport: any HTTPTransport,
    loadJiraSettings: @escaping () -> JiraSettings?, loadGitHubOrganizations: @escaping () -> [String],
    demoSnapshot: ActivitySnapshot? = nil
  ) {
    self.tokenProvider = tokenProvider
    self.transport = transport
    self.loadJiraSettings = loadJiraSettings
    self.loadGitHubOrganizations = loadGitHubOrganizations
    self.demoSnapshot = demoSnapshot
  }

  var isLoading: Bool { loadTask != nil }

  // Try again passes force, so a failed source loads again at once. A call during a load with the same settings waits
  // for that load. New settings start their own load and drop the old one.
  func load(now: Date = Date(), force: Bool = false) async {
    if let demoSnapshot {
      snapshot = demoSnapshot
      return
    }
    let key = LoadKey(organizations: loadGitHubOrganizations(), jiraSettings: loadJiraSettings())
    if let loadTask, loadTask.key == key {
      await loadTask.task.value
      return
    }
    if !force, let loadedAt, key == loadedKey, now.timeIntervalSince(loadedAt) < Self.freshness { return }
    loadTask?.task.cancel()
    if key != loadedKey {
      snapshot = nil
      loadedKey = nil
      loadedAt = nil
    }
    generation += 1
    let task = Task { [generation] in await fetch(key: key, now: now, generation: generation) }
    loadTask = (key, task)
    await task.value
  }

  private func fetch(key: LoadKey, now: Date, generation: Int) async {
    let start = activityFetchStart(now: now, calendar: .current)
    let githubClient = GitHubClient(tokenProvider: tokenProvider, transport: transport, owners: key.organizations)
    let jiraClient = JiraClient(settings: key.jiraSettings, transport: transport)
    async let githubResult = Result { () async throws(SourceFailure) in try await githubClient.fetchActivity(since: start) }
    async let jiraResult = Result { () async throws(SourceFailure) in
      try await jiraClient.fetchCompleted(since: start, now: now)
    }
    var events: [ActivityEvent] = []
    var failures: [ActivitySource: SourceFailure] = [:]
    var partialMetrics: Set<ActivityMetric> = []
    switch await githubResult {
    case .success(let result):
      events += result.events
      partialMetrics.formUnion(result.partialMetrics)
    case .failure(let failure):
      failures[.github] = failure
    }
    switch await jiraResult {
    case .success(let result):
      events += result.events
      if result.isPartial { partialMetrics.insert(.ticketsDone) }
    case .failure(let failure):
      failures[.jira] = failure
    }
    guard generation == self.generation else { return }
    loadTask = nil
    snapshot = ActivitySnapshot(events: events, failures: failures, partialMetrics: partialMetrics)
    // A source that is not set up stays that way, but any other failure loads again on the next open.
    let hasRetryableFailure = failures.values.contains { $0 != .notConfigured }
    loadedAt = hasRetryableFailure ? nil : now
    loadedKey = key
  }
}
