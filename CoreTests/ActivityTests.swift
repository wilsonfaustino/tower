import Core
import Foundation
import Testing

// São Paulo has no daylight saving time, so every day is 24 hours and the expected dates stay simple.
private let calendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
  calendar.locale = Locale(identifier: "en_US")
  return calendar
}()

// Friday, Dec 11 2026, 5:42 PM in São Paulo.
private let now = isoDate("2026-12-11T17:42:00-03:00")

// ICU puts a narrow no-break space before AM and PM.
private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

private func event(
  _ metric: ActivityMetric, _ title: String, _ reference: String, at timestamp: String, branch: String? = nil,
  url: String? = nil
) -> ActivityEvent {
  ActivityEvent(
    metric: metric, title: title, reference: reference,
    url: URL(string: url ?? "https://example.com/\(reference.replacingOccurrences(of: " ", with: ""))")!,
    date: isoDate(timestamp), headBranch: branch)
}

private func snapshot(
  _ events: [ActivityEvent], failures: [ActivitySource: SourceFailure] = [:], partialMetrics: Set<ActivityMetric> = []
) -> ActivitySnapshot {
  ActivitySnapshot(events: events, failures: failures, partialMetrics: partialMetrics)
}

struct ActivityPeriodTests {
  @Test func sevenDaysHasOneBucketPerDayAgainstTheWeekBefore() {
    let buckets = activityBuckets(.sevenDays, now: now, calendar: calendar)
    #expect(buckets.map(\.label) == ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"])
    #expect(buckets[0].current == DateInterval(start: isoDate("2026-12-05T00:00:00-03:00"), end: isoDate("2026-12-06T00:00:00-03:00")))
    #expect(buckets[0].previous == DateInterval(start: isoDate("2026-11-28T00:00:00-03:00"), end: isoDate("2026-11-29T00:00:00-03:00")))
    #expect(buckets[6].detail == "Dec 11")
  }

  @Test func thirtyDaysHasSixFiveDayBuckets() {
    let buckets = activityBuckets(.thirtyDays, now: now, calendar: calendar)
    #expect(buckets.map(\.label) == ["Nov 12", "Nov 17", "Nov 22", "Nov 27", "Dec 2", "Dec 7"])
    #expect(buckets.map(\.detail) == ["Nov 12–16", "Nov 17–21", "Nov 22–26", "Nov 27 – Dec 1", "Dec 2–6", "Dec 7–11"])
    #expect(buckets[5].current.end == isoDate("2026-12-12T00:00:00-03:00"))
    #expect(buckets[0].previous.start == isoDate("2026-10-13T00:00:00-03:00"))
  }

  @Test func todayHasSixFourHourBucketsAgainstYesterday() {
    let buckets = activityBuckets(.today, now: now, calendar: calendar)
    #expect(buckets.map { plain($0.label) } == ["12 AM", "4 AM", "8 AM", "12 PM", "4 PM", "8 PM"])
    #expect(plain(buckets[1].detail) == "4 AM–8 AM")
    #expect(buckets[1].current.start == isoDate("2026-12-11T04:00:00-03:00"))
    #expect(buckets[1].previous.start == isoDate("2026-12-10T04:00:00-03:00"))
  }

  @Test func dayFirstLocaleGetsTheDayRangeBeforeTheMonth() {
    var britishCalendar = calendar
    britishCalendar.locale = Locale(identifier: "en_GB")
    let report = activityReport(
      ActivitySnapshot(events: []), period: .sevenDays, metric: .merged, bucketIndex: nil, now: now,
      calendar: britishCalendar)
    #expect(report.currentRange == "5–11 Dec")
    #expect(report.previousRange == "28 Nov – 4 Dec")
  }

  @Test func fetchStartCoversTheThirtyDaysBeforeTheThirtyDayPeriod() {
    #expect(activityFetchStart(now: now, calendar: calendar) == isoDate("2026-10-13T00:00:00-03:00"))
  }

  @Test func eventOnABoundaryCountsInTheLaterBucketOnly() {
    let events = [
      event(.opened, "Before four", "web #1", at: "2026-12-11T03:59:59-03:00"),
      event(.opened, "At four", "web #2", at: "2026-12-11T04:00:00-03:00"),
      event(.opened, "Yesterday at midnight", "web #3", at: "2026-12-11T00:00:00-03:00"),
    ]
    let report = activityReport(
      snapshot(events), period: .today, metric: .opened, bucketIndex: nil, now: now, calendar: calendar)
    #expect(report.bars.map(\.currentCount) == [2, 1, 0, 0, 0, 0])
    let weekReport = activityReport(
      snapshot(events), period: .sevenDays, metric: .opened, bucketIndex: nil, now: now, calendar: calendar)
    #expect(weekReport.bars.map(\.currentCount) == [0, 0, 0, 0, 0, 0, 3])
  }
}

struct ActivityReportTests {
  @Test func reviewedPRCountsOncePerPeriodAtItsLatestReview() {
    let url = "https://github.com/acme/api/pull/7"
    let events = [
      event(.reviewed, "Add retries", "api #7", at: "2026-12-07T10:00:00-03:00", url: url),
      event(.reviewed, "Add retries", "api #7", at: "2026-12-09T15:00:00-03:00", url: url),
      event(.reviewed, "Add retries", "api #7", at: "2026-12-01T15:00:00-03:00", url: url),
    ]
    let report = activityReport(
      snapshot(events), period: .sevenDays, metric: .reviewed, bucketIndex: nil, now: now, calendar: calendar)
    #expect(report.currentTotal == 1)
    #expect(report.previousTotal == 1)
    #expect(report.bars.map(\.currentCount) == [0, 0, 0, 0, 1, 0, 0])
    #expect(report.items.map(\.when) == ["Dec 9"])
  }

  @Test func bucketFilterListsOnlyThatBucketNewestFirst() {
    let events = [
      event(.merged, "Old", "web #1", at: "2026-12-05T09:00:00-03:00"),
      event(.merged, "Morning", "web #2", at: "2026-12-10T09:00:00-03:00"),
      event(.merged, "Evening", "web #3", at: "2026-12-10T19:00:00-03:00"),
    ]
    let report = activityReport(
      snapshot(events), period: .sevenDays, metric: .merged, bucketIndex: 5, now: now, calendar: calendar)
    #expect(report.items.map(\.event.title) == ["Evening", "Morning"])
    #expect(report.currentTotal == 3)
    #expect(report.bucketIndex == 5)
  }

  @Test func mergedItemShowsItsLinkedTicketKeys() {
    let events = [
      event(.merged, "Cache avatars", "web #221", at: "2026-12-10T09:00:00-03:00", branch: "demo-41-avatars"),
      event(.ticketsDone, "Avatar cache", "DEMO-41", at: "2026-12-10T11:00:00-03:00"),
    ]
    let report = activityReport(
      snapshot(events), period: .sevenDays, metric: .merged, bucketIndex: nil, now: now, calendar: calendar)
    #expect(report.items.map(\.meta) == ["web #221 · DEMO-41"])
  }

  @Test func unavailableSourceHasNoTotalsButTheOtherSourceKeepsThem() {
    let events = [event(.opened, "Opened", "web #1", at: "2026-12-10T09:00:00-03:00")]
    let report = activityReport(
      snapshot(events, failures: [.jira: .notConfigured]), period: .sevenDays, metric: .opened, bucketIndex: nil,
      now: now, calendar: calendar)
    #expect(report.totals[.opened] == 1)
    #expect(report.totals[.ticketsDone] == .some(nil))
    #expect(report.currentRange == "Dec 5–11")
    #expect(report.previousRange == "Nov 28 – Dec 4")
  }
}

struct RecapTextTests {
  @Test func linkedPRAndTicketMakeOneLine() {
    let events = [
      event(.merged, "Cache avatars on disk", "web #221", at: "2026-12-10T09:00:00-03:00", branch: "demo-41-avatars"),
      event(.merged, "DEMO-45 Tidy settings", "api #412", at: "2026-12-08T09:00:00-03:00"),
      event(.opened, "Opened", "web #230", at: "2026-12-09T09:00:00-03:00"),
      event(.reviewed, "Reviewed", "api #7", at: "2026-12-09T09:00:00-03:00"),
      event(.ticketsDone, "Avatar cache", "DEMO-41", at: "2026-12-10T11:00:00-03:00"),
      event(.ticketsDone, "Tidy settings layout", "DEMO-45", at: "2026-12-08T11:00:00-03:00"),
      event(.ticketsDone, "Write the runbook", "DEMO-50", at: "2026-12-09T11:00:00-03:00"),
      event(.merged, "Too old", "web #100", at: "2026-12-04T23:59:00-03:00"),
    ]
    #expect(
      recapText(snapshot(events), period: .sevenDays, now: now, calendar: calendar) == """
        Dec 5–11 · My activity
        2 PRs merged · 1 PR opened
        1 PR reviewed · 3 tickets done

        Completed work
        • Cache avatars on disk (web #221, DEMO-41)
        • Write the runbook (DEMO-50)
        • DEMO-45 Tidy settings (api #412, DEMO-45)
        """)
  }

  @Test func missingSourcesSayWhatTheRecapLeavesOut() {
    let events = [event(.merged, "Ship it", "web #1", at: "2026-12-11T09:00:00-03:00")]
    #expect(
      recapText(
        snapshot(events, failures: [.jira: .network], partialMetrics: [.merged]), period: .today, now: now,
        calendar: calendar)
        == """
        Dec 11 · My activity
        at least 1 PR merged · 0 PRs opened
        0 PRs reviewed · Tickets done: unavailable

        Completed work
        • Ship it (web #1)

        GitHub results are incomplete, so some pull requests may be missing.
        Jira did not load, so this recap leaves out tickets.
        """)
  }

  @Test func incompleteCountsMakeNoExactOrZeroClaim() {
    let recap = recapText(
      snapshot([], partialMetrics: [.merged, .ticketsDone]), period: .sevenDays, now: now, calendar: calendar)
    #expect(recap.contains("at least 0 PRs merged · 0 PRs opened"))
    #expect(recap.contains("0 PRs reviewed · at least 0 tickets done"))
    #expect(recap.contains("Completed work\nNo completed work loaded.\n"))
    #expect(recap.hasSuffix("Jira results are incomplete, so some tickets may be missing."))
  }

  @Test func emptyPeriodSaysSo() {
    #expect(
      recapText(snapshot([]), period: .thirtyDays, now: now, calendar: calendar).hasSuffix(
        "Completed work\nNo completed work in this period."))
    #expect(
      recapText(snapshot([], failures: [.jira: .network]), period: .thirtyDays, now: now, calendar: calendar).contains(
        "Completed work\nNo completed work loaded.\n"))
  }
}

private struct StubTokenProvider: GitHubTokenProvider {
  func token() async throws(SourceFailure) -> String { "token" }
}

private func requestBody(_ request: URLRequest) throws -> (query: String, variables: [String: Any]) {
  let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
  return (body["query"] as! String, body["variables"] as? [String: Any] ?? [:])
}

private func searchPage(_ nodes: [[String: Any]], hasNextPage: Bool = false, cursor: String? = nil) -> Data {
  var pageInfo: [String: Any] = ["hasNextPage": hasNextPage]
  pageInfo["endCursor"] = cursor
  return try! JSONSerialization.data(withJSONObject: ["data": ["search": ["pageInfo": pageInfo, "nodes": nodes]]])
}

struct GitHubActivityTests {
  private let start = isoDate("2026-10-13T00:00:00-03:00")

  @Test func readsMergedOpenedAndReviewedEventsAtTheirOwnDates() async throws {
    let transport = StubTransport { request in
      let (query, variables) = try requestBody(request)
      if query.contains("viewer { login }") { return (Data(#"{"data":{"viewer":{"login":"me"}}}"#.utf8), 200) }
      let searchQuery = variables["searchQuery"] as! String
      let pullRequest: [String: Any] = [
        "number": 9, "title": "Add retries", "url": "https://github.com/acme/api/pull/9", "repository": ["name": "api"],
        "createdAt": "2026-12-01T10:00:00Z", "mergedAt": "2026-12-03T10:00:00Z", "headRefName": "demo-9",
        "reviews": ["pageInfo": ["hasPreviousPage": false], "nodes": [["submittedAt": "2026-12-02T10:00:00Z"], ["submittedAt": NSNull()], ["submittedAt": "2026-09-01T10:00:00Z"]]],
      ]
      #expect(variables["includeReviews"] as? Bool == searchQuery.contains("reviewed-by"))
      // An empty object is a search hit that is not a PR.
      return (searchPage([pullRequest, [:]]), 200)
    }
    let client = GitHubClient(tokenProvider: StubTokenProvider(), transport: transport, owners: ["acme"])
    let result = try await client.fetchActivity(since: start)
    #expect(result.partialMetrics.isEmpty)
    let summary = result.events.map { "\($0.metric) \($0.reference) \($0.date.formatted(.iso8601)) \($0.headBranch ?? "-")" }.sorted()
    #expect(summary == [
      "merged api #9 2026-12-03T10:00:00Z demo-9",
      "opened api #9 2026-12-01T10:00:00Z -",
      "reviewed api #9 2026-12-02T10:00:00Z -",
    ])
    let searchQueries = try transport.requests.compactMap { try requestBody($0).variables["searchQuery"] as? String }.sorted()
    let since = localTimestamp(start)
    #expect(searchQueries == [
      "is:pr author:@me created:>=\(since) sort:created-desc org:acme",
      "is:pr author:@me is:merged merged:>=\(since) sort:created-desc org:acme",
      "is:pr reviewed-by:@me -author:@me updated:>=\(since) sort:updated-desc org:acme",
    ])
  }

  @Test func searchThatKeepsSendingPagesIsPartial() async throws {
    let transport = StubTransport { request in
      let (query, variables) = try requestBody(request)
      if query.contains("viewer { login }") { return (Data(#"{"data":{"viewer":{"login":"me"}}}"#.utf8), 200) }
      let cursor = (variables["cursor"] as? String).flatMap(Int.init) ?? 0
      return (searchPage([], hasNextPage: true, cursor: String(cursor + 1)), 200)
    }
    let result = try await GitHubClient(tokenProvider: StubTokenProvider(), transport: transport).fetchActivity(since: start)
    #expect(result.partialMetrics == [.merged, .opened, .reviewed])
    // One viewer request and ten pages for each of the three searches.
    #expect(transport.requests.count == 31)
  }

  @Test func searchWithErrorsKeepsItsNodesButIsPartial() async throws {
    let transport = StubTransport { request in
      let (query, variables) = try requestBody(request)
      if query.contains("viewer { login }") { return (Data(#"{"data":{"viewer":{"login":"me"}}}"#.utf8), 200) }
      guard (variables["searchQuery"] as! String).contains("is:merged") else { return (searchPage([]), 200) }
      let pullRequest: [String: Any] = [
        "number": 9, "title": "Add retries", "url": "https://github.com/acme/api/pull/9", "repository": ["name": "api"],
        "mergedAt": "2026-12-03T10:00:00Z",
      ]
      // GitHub sends null for a hit it could not resolve, such as a PR in an org that needs SAML sign-in.
      let body: [String: Any] = [
        "data": ["search": ["pageInfo": ["hasNextPage": false], "nodes": [pullRequest, NSNull()]]],
        "errors": [["message": "Resource protected by organization SAML enforcement."]],
      ]
      return (try JSONSerialization.data(withJSONObject: body), 200)
    }
    let result = try await GitHubClient(tokenProvider: StubTokenProvider(), transport: transport).fetchActivity(since: start)
    #expect(result.partialMetrics == [.merged])
    #expect(result.events.map(\.reference) == ["api #9"])
  }

  // Reviews come newest first in a window of 20, so an older review the window drops may still be inside the period.
  @Test(arguments: [("2026-11-01T10:00:00Z", true), ("2026-10-01T10:00:00Z", false)])
  func droppedOlderReviewsArePartialOnlyInsideThePeriod(oldestReturned: String, isPartial: Bool) async throws {
    let transport = StubTransport { request in
      let (query, variables) = try requestBody(request)
      if query.contains("viewer { login }") { return (Data(#"{"data":{"viewer":{"login":"me"}}}"#.utf8), 200) }
      #expect(query.contains("pageInfo { hasPreviousPage }"))
      guard (variables["searchQuery"] as! String).contains("reviewed-by") else { return (searchPage([]), 200) }
      let pullRequest: [String: Any] = [
        "number": 9, "title": "Add retries", "url": "https://github.com/acme/api/pull/9", "repository": ["name": "api"],
        "reviews": [
          "pageInfo": ["hasPreviousPage": true],
          "nodes": [["submittedAt": oldestReturned], ["submittedAt": "2026-12-02T10:00:00Z"]],
        ],
      ]
      return (searchPage([pullRequest]), 200)
    }
    let result = try await GitHubClient(tokenProvider: StubTokenProvider(), transport: transport).fetchActivity(since: start)
    #expect(result.partialMetrics == (isPartial ? [.reviewed] : []))
  }

  @Test func authenticationFailureWins() async throws {
    let transport = StubTransport { request in
      let (query, variables) = try requestBody(request)
      if query.contains("viewer { login }") { return (Data(#"{"data":{"viewer":{"login":"me"}}}"#.utf8), 200) }
      return (Data(), (variables["searchQuery"] as! String).contains("reviewed-by") ? 401 : 500)
    }
    await #expect(throws: SourceFailure.authentication) {
      try await GitHubClient(tokenProvider: StubTokenProvider(), transport: transport).fetchActivity(since: start)
    }
  }
}

// The client sends the start in the machine time zone with its offset.
private func localTimestamp(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
  return formatter.string(from: date)
}

struct JiraActivityTests {
  private let settings = JiraSettings(siteURL: URL(string: "https://acme.atlassian.net")!, email: "me@acme.com", apiToken: "t")

  @Test func datesTicketsByTheirMoveToDone() async throws {
    let page = Data(
      #"""
      {"isLast":true,"issues":[
        {"key":"DEMO-1","fields":{"summary":"Moved","status":{"name":"Done"},"updated":"2026-12-10T09:00:00.000+0000","statuscategorychangedate":"2026-12-08T09:00:00.000+0000","resolutiondate":"2026-12-07T09:00:00.000+0000"}},
        {"key":"DEMO-2","fields":{"summary":"Resolved","status":{"name":"Done"},"updated":"2026-12-10T09:00:00.000+0000","statuscategorychangedate":null,"resolutiondate":"2026-12-07T09:00:00.000+0000"}},
        {"key":"DEMO-3","fields":{"summary":"Too old","status":{"name":"Done"},"updated":"2026-12-10T09:00:00.000+0000","statuscategorychangedate":"2026-10-01T09:00:00.000+0000"}}
      ]}
      """#.utf8)
    let transport = StubTransport { _ in (page, 200) }
    let result = try await JiraClient(settings: settings, transport: transport)
      .fetchCompleted(since: isoDate("2026-10-13T03:00:00Z"), now: now)
    #expect(!result.isPartial)
    #expect(result.events.map(\.reference) == ["DEMO-1", "DEMO-2"])
    #expect(result.events.map(\.date) == [isoDate("2026-12-08T09:00:00Z"), isoDate("2026-12-07T09:00:00Z")])
    #expect(result.events.first?.url == URL(string: "https://acme.atlassian.net/browse/DEMO-1"))
    let body = try #require(try JSONSerialization.jsonObject(with: transport.requests[0].httpBody!) as? [String: Any])
    #expect(
      body["jql"] as? String
        == "assignee = currentUser() AND statusCategory = Done AND updated >= -61d ORDER BY updated DESC")
  }

  // Without a status category change or a resolution date, Tower can not tell when the ticket reached Done.
  @Test func undatedTicketIsLeftOutAndMakesTheCountPartial() async throws {
    let page = Data(
      #"""
      {"isLast":true,"issues":[
        {"key":"DEMO-1","fields":{"summary":"Moved","status":{"name":"Done"},"updated":"2026-12-10T09:00:00.000+0000","statuscategorychangedate":"2026-12-08T09:00:00.000+0000"}},
        {"key":"DEMO-2","fields":{"summary":"Commented today","status":{"name":"Done"},"updated":"2026-12-11T09:00:00.000+0000","statuscategorychangedate":null,"resolutiondate":null}}
      ]}
      """#.utf8)
    let result = try await JiraClient(settings: settings, transport: StubTransport { _ in (page, 200) })
      .fetchCompleted(since: isoDate("2026-10-13T03:00:00Z"), now: now)
    #expect(result.events.map(\.reference) == ["DEMO-1"])
    #expect(result.isPartial)
  }

  @Test func undatedTicketLastUpdatedBeforeThePeriodIsNotPartial() async throws {
    let page = Data(
      #"""
      {"isLast":true,"issues":[
        {"key":"DEMO-2","fields":{"summary":"Old","status":{"name":"Done"},"updated":"2026-10-12T09:00:00.000+0000"}}
      ]}
      """#.utf8)
    let result = try await JiraClient(settings: settings, transport: StubTransport { _ in (page, 200) })
      .fetchCompleted(since: isoDate("2026-10-13T03:00:00Z"), now: now)
    #expect(result.events.isEmpty)
    #expect(!result.isPartial)
  }

  @Test func withoutSettingsItIsNotConfigured() async {
    await #expect(throws: SourceFailure.notConfigured) {
      try await JiraClient(settings: nil, transport: StubTransport { _ in (Data(), 200) })
        .fetchCompleted(since: now, now: now)
    }
  }
}
