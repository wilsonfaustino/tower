import Foundation

// The Activity screen reads these searches only when it opens, never on the queue refresh.
extension GitHubClient {
  // Reads PRs merged, PRs opened and the owner's reviews since `start`, and the metrics whose search stopped at its cap.
  public func fetchActivity(
    since start: Date
  ) async throws(SourceFailure) -> (events: [ActivityEvent], partialMetrics: Set<ActivityMetric>) {
    let token = try await tokenProvider.token()
    let viewer: ActivityViewerResponse = try await sendGraphQL(
      token: token, query: "query { viewer { login } }", variables: [:])
    guard let login = viewer.data?.viewer.login else {
      throw .unexpected(viewer.errors?.first?.message ?? "GitHub response has no data")
    }
    let since = Self.timestampFormatter.string(from: start)
    // Newest first, so a cap drops the oldest results, which only the 30-day comparison reads.
    let searches: [ActivitySearch] = [
      ActivitySearch(
        kind: .merged, query: "is:pr author:@me is:merged merged:>=\(since) sort:created-desc\(ownerQualifiers)"),
      ActivitySearch(kind: .opened, query: "is:pr author:@me created:>=\(since) sort:created-desc\(ownerQualifiers)"),
      ActivitySearch(
        kind: .reviewed, query: "is:pr reviewed-by:@me -author:@me updated:>=\(since) sort:updated-desc\(ownerQualifiers)"),
    ]
    let results = await withTaskGroup(of: (Int, Result<([ActivityNode], Bool), SourceFailure>).self) { group in
      for (index, search) in searches.enumerated() {
        // A return inside the do-catch made Release builds send index 0 for every task. Keep it outside.
        group.addTask {
          let result: Result<([ActivityNode], Bool), SourceFailure>
          do throws(SourceFailure) {
            result = .success(try await activityNodes(token: token, search: search, login: login))
          } catch {
            result = .failure(error)
          }
          return (index, result)
        }
      }
      var results: [Result<([ActivityNode], Bool), SourceFailure>?] = Array(repeating: nil, count: searches.count)
      for await (index, result) in group { results[index] = result }
      return results.compactMap(\.self)
    }
    // An authentication failure wins, so the panel asks the owner to sign in again.
    if results.contains(where: { if case .failure(.authentication) = $0 { true } else { false } }) {
      throw .authentication
    }
    var events: [ActivityEvent] = []
    var partialMetrics: Set<ActivityMetric> = []
    for (search, result) in zip(searches, results) {
      let (nodes, isPartial) = try result.get()
      if isPartial || nodes.contains(where: { $0.missesReviews(since: start) }) { partialMetrics.insert(search.kind) }
      events += nodes.flatMap { $0.events(kind: search.kind, since: start) }
    }
    return (events, partialMetrics)
  }

  private func activityNodes(
    token: String, search: ActivitySearch, login: String
  ) async throws(SourceFailure) -> ([ActivityNode], Bool) {
    var nodes: [ActivityNode] = []
    // GitHub sends data and errors together when it could not resolve some hits. Those come as null nodes.
    var hasErrors = false
    var cursor: String?
    var usedCursors: Set<String> = []
    for _ in 0..<activityMaxPages {
      var variables: [String: Any] = [
        "searchQuery": search.query, "pageSize": search.kind == .reviewed ? 25 : 50, "reviewer": login,
        "includeReviews": search.kind == .reviewed,
      ]
      if let cursor { variables["cursor"] = cursor }
      let response: ActivitySearchResponse = try await sendGraphQL(
        token: token, query: activitySearchQuery, variables: variables)
      guard let page = response.data?.search else {
        throw .unexpected(response.errors?.first?.message ?? "GitHub response has no data")
      }
      nodes += page.nodes.compactMap(\.self)
      if !(response.errors ?? []).isEmpty || page.nodes.contains(where: { $0 == nil }) { hasErrors = true }
      guard page.pageInfo.hasNextPage else { return (nodes, hasErrors) }
      guard let endCursor = page.pageInfo.endCursor, usedCursors.insert(endCursor).inserted else {
        throw .unexpected("GitHub search page has no new cursor")
      }
      cursor = endCursor
    }
    return (nodes, true)
  }
}

// Caps each search at 10 pages: 500 merged or opened PRs, or 250 reviewed PRs.
private let activityMaxPages = 10

private struct ActivitySearch {
  var kind: ActivityMetric
  var query: String
}

// A PR has a review from the owner per review round. The newest 20 are almost always enough for 60 days.
private let activitySearchQuery = """
  query($searchQuery: String!, $pageSize: Int!, $cursor: String, $reviewer: String!, $includeReviews: Boolean!) {
    search(type: ISSUE, query: $searchQuery, first: $pageSize, after: $cursor) {
      pageInfo { hasNextPage endCursor }
      nodes { ... on PullRequest {
        number title url createdAt mergedAt headRefName repository { name }
        reviews(author: $reviewer, last: 20) @include(if: $includeReviews) {
          pageInfo { hasPreviousPage } nodes { submittedAt }
        }
      } }
    }
  }
  """

private struct ActivityViewerResponse: Decodable {
  struct Payload: Decodable { var viewer: Viewer }
  struct Viewer: Decodable { var login: String }
  struct ErrorMessage: Decodable { var message: String }

  var data: Payload?
  var errors: [ErrorMessage]?
}

private struct ActivitySearchResponse: Decodable {
  struct Payload: Decodable { var search: Search }
  struct Search: Decodable {
    var pageInfo: PageInfo
    var nodes: [ActivityNode?]
  }
  struct PageInfo: Decodable {
    var hasNextPage: Bool
    var endCursor: String?
  }
  struct ErrorMessage: Decodable { var message: String }

  var data: Payload?
  var errors: [ErrorMessage]?
}

// Search can return non-PR nodes as empty objects, so every field is optional.
private struct ActivityNode: Decodable {
  struct Repository: Decodable { var name: String }
  struct Reviews: Decodable {
    struct PageInfo: Decodable { var hasPreviousPage: Bool }
    var pageInfo: PageInfo
    var nodes: [Review]
  }
  // A pending review has no submit date.
  struct Review: Decodable { var submittedAt: Date? }

  var number: Int?
  var title: String?
  var url: URL?
  var createdAt: Date?
  var mergedAt: Date?
  var headRefName: String?
  var repository: Repository?
  var reviews: Reviews?

  // The reviews window dropped older reviews, and the oldest it kept is in the period, so a dropped one may be too.
  func missesReviews(since start: Date) -> Bool {
    guard let reviews, reviews.pageInfo.hasPreviousPage else { return false }
    return (reviews.nodes.compactMap(\.submittedAt).min() ?? .distantFuture) >= start
  }

  func events(kind: ActivityMetric, since start: Date) -> [ActivityEvent] {
    guard let number, let title, let url, let repository else { return [] }
    let dates: [Date] =
      switch kind {
      case .merged: mergedAt.map { [$0] } ?? []
      case .opened: createdAt.map { [$0] } ?? []
      case .reviewed: (reviews?.nodes ?? []).compactMap(\.submittedAt)
      case .ticketsDone: []
      }
    return dates.filter { $0 >= start }.map { date in
      ActivityEvent(
        metric: kind, title: title, reference: "\(repository.name) #\(number)", url: url, date: date,
        headBranch: kind == .merged ? headRefName : nil)
    }
  }
}
