import Foundation

public struct JiraSettings: Equatable, Sendable {
  public var siteURL: URL
  public var email: String
  public var apiToken: String

  public init(siteURL: URL, email: String, apiToken: String) {
    self.siteURL = siteURL
    self.email = email
    self.apiToken = apiToken
  }
}

public struct JiraClient: Sendable {
  // Status names differ by ticket type, so filter on the status category only.
  private static let jql = "assignee = currentUser() AND statusCategory = \"In Progress\" ORDER BY updated ASC"
  private static let maxResults = 50
  // Caps the fetch at 250 tickets, so a response that always sends a token cannot loop.
  private static let maxPages = 5

  private let settings: JiraSettings?
  private let transport: HTTPTransport

  public init(settings: JiraSettings?, transport: HTTPTransport) {
    self.settings = settings
    self.transport = transport
  }

  public func fetch() async throws(SourceFailure) -> [JiraTicket] {
    guard let settings else { throw .notConfigured }
    let (issues, _) = try await search(settings: settings, jql: Self.jql, fields: ["summary", "status", "updated", "issuetype"])
    return issues.map { issue in
      JiraTicket(
        key: issue.key, summary: issue.fields.summary, statusName: issue.fields.status.name,
        updatedAt: issue.fields.updated, url: settings.siteURL.appending(path: "browse/\(issue.key)"),
        issueTypeName: issue.fields.issuetype?.name)
    }
  }

  // Tickets assigned to the owner that moved to Done since `start`. Partial is true when the search stopped at its cap
  // or a ticket that may be in the period has no done date.
  public func fetchCompleted(since start: Date, now: Date) async throws(SourceFailure) -> (
    events: [ActivityEvent], isPartial: Bool
  ) {
    guard let settings else { throw .notConfigured }
    // JQL reads an absolute date in the Jira profile time zone, so ask for whole days back and filter here.
    // A move to Done updates the ticket, so `updated` finds every ticket done since then, and some done earlier.
    let days = Int((now.timeIntervalSince(start) / 86_400).rounded(.up)) + 1
    let jql = "assignee = currentUser() AND statusCategory = Done AND updated >= -\(days)d ORDER BY updated DESC"
    let (issues, isPartial) = try await search(
      settings: settings, jql: jql,
      fields: ["summary", "status", "updated", "issuetype", "statuscategorychangedate", "resolutiondate"])
    var hasUndatedTicket = false
    let events = issues.compactMap { issue -> ActivityEvent? in
      // The status category change is when the ticket reached Done. The resolution date is the next best guess.
      guard let doneAt = issue.fields.statuscategorychangedate ?? issue.fields.resolutiondate else {
        // `updated` is no done date: a comment today would count an old ticket. It can only bound the done date.
        if issue.fields.updated >= start { hasUndatedTicket = true }
        return nil
      }
      guard doneAt >= start else { return nil }
      return ActivityEvent(
        metric: .ticketsDone, title: issue.fields.summary, reference: issue.key,
        url: settings.siteURL.appending(path: "browse/\(issue.key)"), date: doneAt)
    }
    return (events, isPartial || hasUndatedTicket)
  }

  // Partial is true when the last page still had a next page token.
  private func search(
    settings: JiraSettings, jql: String, fields: [String]
  ) async throws(SourceFailure) -> ([SearchResponse.Issue], Bool) {
    var request = URLRequest(url: settings.siteURL.appending(path: "rest/api/3/search/jql"))
    request.httpMethod = "POST"
    let credentials = Data("\(settings.email):\(settings.apiToken)".utf8).base64EncodedString()
    request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    var issues: [SearchResponse.Issue] = []
    var nextPageToken: String?
    for _ in 0..<Self.maxPages {
      var body: [String: Any] = ["jql": jql, "fields": fields, "maxResults": Self.maxResults]
      body["nextPageToken"] = nextPageToken
      request.httpBody = try? JSONSerialization.data(withJSONObject: body)

      let data = try await sendMapped(request, transport: transport)
      let response: SearchResponse
      do {
        response = try Self.decoder.decode(SearchResponse.self, from: data)
      } catch {
        throw .unexpected("Jira response did not decode")
      }
      issues += response.issues
      nextPageToken = response.nextPageToken
      if response.isLast == true || nextPageToken == nil { return (issues, false) }
    }
    return (issues, true)
  }

  // Jira sends "2027-01-12T09:00:00.000+0000": fractional seconds and no colon in the offset.
  private static let decoder: JSONDecoder = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .formatted(formatter)
    return decoder
  }()
}

private struct SearchResponse: Decodable {
  struct Issue: Decodable {
    var key: String
    var fields: Fields
  }
  struct Fields: Decodable {
    var summary: String
    var status: Status
    var updated: Date
    // Optional, so a ticket without a readable type still shows, with the fallback icon.
    var issuetype: IssueType?
    // Only the completed-ticket search asks for these. Either can be null.
    var statuscategorychangedate: Date?
    var resolutiondate: Date?
  }
  struct Status: Decodable { var name: String }
  struct IssueType: Decodable { var name: String? }

  var issues: [Issue]
  var nextPageToken: String?
  var isLast: Bool?
}
