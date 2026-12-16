import Foundation

// The four counts on the Activity screen. GitHub gives the first three and Jira the last.
public enum ActivityMetric: Int, CaseIterable, Sendable {
  case merged, opened, reviewed, ticketsDone

  public var label: String {
    switch self {
    case .merged: "PRs merged"
    case .opened: "PRs opened"
    case .reviewed: "PRs reviewed"
    case .ticketsDone: "Tickets done"
    }
  }

  public var singularLabel: String {
    switch self {
    case .merged: "PR merged"
    case .opened: "PR opened"
    case .reviewed: "PR reviewed"
    case .ticketsDone: "Ticket done"
    }
  }

  public var listTitle: String {
    switch self {
    case .merged: "Merged PRs"
    case .opened: "Opened PRs"
    case .reviewed: "Reviewed PRs"
    case .ticketsDone: "Completed tickets"
    }
  }

  public var source: ActivitySource { self == .ticketsDone ? .jira : .github }

  // "1 PR merged", "3 tickets done".
  public func phrase(count: Int) -> String {
    let noun = count == 1 ? singularLabel : label
    return "\(count) \(self == .ticketsDone ? noun.lowercased() : noun)"
  }

  // The words after the count, for "No PRs merged in this interval."
  public var lowercasedLabel: String { self == .ticketsDone ? "tickets done" : label }
}

public enum ActivitySource: Hashable, Sendable {
  case github, jira

  public var name: String { self == .github ? "GitHub" : "Jira" }
}

// Partial means some of the metric's results did not load or had no date, so its count is a lower bound.
public enum ActivitySourceStatus: Equatable, Sendable {
  case complete, partial, unavailable(SourceFailure)
}

// One thing the owner did. A PR the owner reviewed three times gives three reviewed events, one per review.
public struct ActivityEvent: Equatable, Sendable, Identifiable {
  public var metric: ActivityMetric
  public var title: String
  // "web #220" for a PR, "DEMO-41" for a ticket.
  public var reference: String
  public var url: URL
  public var date: Date
  // Only on merged PRs, to link them to tickets.
  public var headBranch: String?

  public init(metric: ActivityMetric, title: String, reference: String, url: URL, date: Date, headBranch: String? = nil) {
    self.metric = metric
    self.title = title
    self.reference = reference
    self.url = url
    self.date = date
    self.headBranch = headBranch
  }

  public var id: String { "\(metric.rawValue):\(url.absoluteString)" }
}

public struct ActivitySnapshot: Equatable, Sendable {
  public var events: [ActivityEvent]
  // A source with an entry did not load, so its metrics have no count.
  public var failures: [ActivitySource: SourceFailure]
  public var partialMetrics: Set<ActivityMetric>

  public init(
    events: [ActivityEvent], failures: [ActivitySource: SourceFailure] = [:], partialMetrics: Set<ActivityMetric> = []
  ) {
    self.events = events
    self.failures = failures
    self.partialMetrics = partialMetrics
  }

  public func status(of metric: ActivityMetric) -> ActivitySourceStatus {
    if let failure = failures[metric.source] { return .unavailable(failure) }
    return partialMetrics.contains(metric) ? .partial : .complete
  }
}

public enum ActivityPeriod: Int, CaseIterable, Sendable {
  case today = 1
  case sevenDays = 7
  case thirtyDays = 30

  public var title: String {
    switch self {
    case .today: "Today"
    case .sevenDays: "7 days"
    case .thirtyDays: "30 days"
    }
  }
}

// One chart bar: a slice of the period and the same slice of the period before it.
public struct ActivityBucket: Equatable, Sendable {
  public var label: String
  public var detail: String
  public var current: DateInterval
  public var previous: DateInterval
}

// Today has six 4-hour buckets, 7 days one bucket per day, and 30 days six 5-day buckets.
public func activityBuckets(_ period: ActivityPeriod, now: Date, calendar: Calendar) -> [ActivityBucket] {
  let formatter = ActivityFormatter(calendar: calendar)
  let today = calendar.startOfDay(for: now)
  func day(_ offset: Int, from start: Date = today) -> Date { calendar.date(byAdding: .day, value: offset, to: start)! }
  switch period {
  case .today:
    // Wall-clock hours, so the buckets stay at 4 AM, 8 AM and so on across a daylight saving change.
    func hourBoundaries(of dayStart: Date) -> [Date] {
      (0..<6).map { calendar.date(bySettingHour: $0 * 4, minute: 0, second: 0, of: dayStart)! } + [day(1, from: dayStart)]
    }
    let currentBoundaries = hourBoundaries(of: today)
    let previousBoundaries = hourBoundaries(of: day(-1))
    return (0..<6).map { index in
      ActivityBucket(
        label: formatter.hour(currentBoundaries[index]),
        detail: "\(formatter.hour(currentBoundaries[index]))–\(formatter.hour(currentBoundaries[index + 1]))",
        current: DateInterval(start: currentBoundaries[index], end: currentBoundaries[index + 1]),
        previous: DateInterval(start: previousBoundaries[index], end: previousBoundaries[index + 1]))
    }
  case .sevenDays, .thirtyDays:
    let bucketDays = period == .sevenDays ? 1 : 5
    let bucketCount = period.rawValue / bucketDays
    return (0..<bucketCount).map { index in
      let start = day(index * bucketDays - (period.rawValue - 1))
      let end = day(bucketDays, from: start)
      let lastDay = day(bucketDays - 1, from: start)
      return ActivityBucket(
        label: bucketDays == 1 ? formatter.weekday(start) : formatter.monthDay(start),
        detail: formatter.range(from: start, through: lastDay),
        current: DateInterval(start: start, end: end),
        previous: DateInterval(start: day(-period.rawValue, from: start), end: day(-period.rawValue, from: end)))
    }
  }
}

// The oldest moment any period reads: the start of the 30 days before the 30-day period.
public func activityFetchStart(now: Date, calendar: Calendar) -> Date {
  activityBuckets(.thirtyDays, now: now, calendar: calendar)[0].previous.start
}

// The events of one metric in an interval, newest first. A reviewed PR counts once, at its latest review there.
public func activityEvents(_ events: [ActivityEvent], metric: ActivityMetric, in interval: DateInterval) -> [ActivityEvent] {
  let inside = events.filter { $0.metric == metric && $0.date >= interval.start && $0.date < interval.end }
  let distinct =
    metric == .reviewed
    ? Array(Dictionary(grouping: inside, by: \.url).values.map { $0.max { $0.date < $1.date }! }) : inside
  return distinct.sorted { $0.date > $1.date }
}

public struct ActivityReport: Equatable, Sendable {
  public struct Bar: Equatable, Sendable {
    public var bucket: ActivityBucket
    public var currentCount: Int
    public var previousCount: Int
  }

  public struct Item: Equatable, Sendable, Identifiable {
    public var event: ActivityEvent
    // The reference, then the keys of linked tickets on a merged PR: "web #220 · DEMO-41".
    public var meta: String
    public var when: String
    public var id: String { event.id }
  }

  public var interval: DateInterval
  public var bars: [Bar]
  public var currentRange: String
  public var previousRange: String
  public var currentTotal: Int
  public var previousTotal: Int
  public var items: [Item]
  // Nil when the metric's source is unavailable.
  public var totals: [ActivityMetric: Int?]
  public var bucketIndex: Int?
}

public func activityReport(
  _ snapshot: ActivitySnapshot, period: ActivityPeriod, metric: ActivityMetric, bucketIndex: Int?, now: Date,
  calendar: Calendar
) -> ActivityReport {
  let formatter = ActivityFormatter(calendar: calendar)
  let window = activityWindow(period, now: now, calendar: calendar)
  let buckets = window.buckets
  let current = activityEvents(snapshot.events, metric: metric, in: window.current)
  let previous = activityEvents(snapshot.events, metric: metric, in: window.previous)
  let bars = buckets.map { bucket in
    ActivityReport.Bar(
      bucket: bucket, currentCount: current.filter { bucket.current.containsHalfOpen($0.date) }.count,
      previousCount: previous.filter { bucket.previous.containsHalfOpen($0.date) }.count)
  }
  let selectedBucket = bucketIndex.flatMap { buckets.indices.contains($0) ? buckets[$0] : nil }
  let listed = selectedBucket.map { bucket in current.filter { bucket.current.containsHalfOpen($0.date) } } ?? current
  let tickets = activityEvents(snapshot.events, metric: .ticketsDone, in: window.current)
  let items = listed.map { event in
    ActivityReport.Item(
      event: event,
      meta: ([event.reference] + linkedTickets(of: event, in: tickets).map(\.reference)).joined(separator: " · "),
      when: period == .today ? formatter.time(event.date) : formatter.monthDay(event.date))
  }
  var totals: [ActivityMetric: Int?] = [:]
  for eachMetric in ActivityMetric.allCases {
    totals[eachMetric] =
      isUnavailable(snapshot.status(of: eachMetric))
      ? nil : activityEvents(snapshot.events, metric: eachMetric, in: window.current).count
  }
  return ActivityReport(
    interval: window.current, bars: bars, currentRange: window.currentRange, previousRange: window.previousRange, currentTotal: current.count,
    previousTotal: previous.count, items: items, totals: totals, bucketIndex: selectedBucket == nil ? nil : bucketIndex)
}

// Both recap formats group linked tickets under their merged PR. Image highlights use just the event.
public struct RecapWork: Identifiable, Sendable {
  public let event: ActivityEvent
  public let linkedReferences: [String]
  public var id: String { event.id }
}

public func recapWork(_ snapshot: ActivitySnapshot, in interval: DateInterval) -> [RecapWork] {
  let merged = activityEvents(snapshot.events, metric: .merged, in: interval)
  let tickets = activityEvents(snapshot.events, metric: .ticketsDone, in: interval)
  var linkedTicketIds: Set<String> = []
  var work = merged.map { pullRequest in
    let linked = linkedTickets(of: pullRequest, in: tickets)
    linkedTicketIds.formUnion(linked.map(\.id))
    return RecapWork(event: pullRequest, linkedReferences: linked.map(\.reference))
  }
  work += tickets.filter { !linkedTicketIds.contains($0.id) }.map { RecapWork(event: $0, linkedReferences: []) }
  return work.sorted { $0.event.date > $1.event.date }
}

// The plain text Recap shows and Copy puts on the pasteboard. A merged PR and its tickets make one line.
public func recapText(_ snapshot: ActivitySnapshot, period: ActivityPeriod, now: Date, calendar: Calendar) -> String {
  let window = activityWindow(period, now: now, calendar: calendar)
  func countText(_ metric: ActivityMetric) -> String {
    let count = activityEvents(snapshot.events, metric: metric, in: window.current).count
    switch snapshot.status(of: metric) {
    case .complete: return metric.phrase(count: count)
    case .partial: return "at least \(metric.phrase(count: count))"
    case .unavailable: return "\(metric.label): unavailable"
    }
  }
  let work = recapWork(snapshot, in: window.current)
  var lines = [
    "\(window.currentRange) · My activity",
    "\(countText(.merged)) · \(countText(.opened))",
    "\(countText(.reviewed)) · \(countText(.ticketsDone))",
    "",
    "Completed work",
  ]
  // With results missing, an empty list says nothing about the period.
  let isWorkComplete = [ActivityMetric.merged, .ticketsDone].allSatisfy { snapshot.status(of: $0) == .complete }
  let emptyText = isWorkComplete ? "No completed work in this period." : "No completed work loaded."
  lines += work.isEmpty ? [emptyText] : work.map { item in
    let references = [item.event.reference] + item.linkedReferences
    return "• \(item.event.title) (\(references.joined(separator: ", ")))"
  }
  let notes = [ActivitySource.github, .jira].compactMap { source -> String? in
    let leftOut = source == .github ? "pull requests" : "tickets"
    switch snapshot.failures[source] {
    case .notConfigured?: return "\(source.name) is not set up, so this recap leaves out \(leftOut)."
    case .some: return "\(source.name) did not load, so this recap leaves out \(leftOut)."
    case nil:
      let isPartial = snapshot.partialMetrics.contains { $0.source == source }
      return isPartial ? "\(source.name) results are incomplete, so some \(leftOut) may be missing." : nil
    }
  }
  if !notes.isEmpty { lines += [""] + notes }
  return lines.joined(separator: "\n")
}

public func isUnavailable(_ status: ActivitySourceStatus) -> Bool {
  if case .unavailable = status { true } else { false }
}

// A ticket links to a merged PR when its key is in the PR title or head branch, as in Tidy.
private func linkedTickets(of event: ActivityEvent, in tickets: [ActivityEvent]) -> [ActivityEvent] {
  guard event.metric == .merged else { return [] }
  return tickets.filter { ticket in
    ticketKey(ticket.reference, matches: event.title) || event.headBranch.map { ticketKey(ticket.reference, matches: $0) } == true
  }.sorted { $0.reference < $1.reference }
}

private struct ActivityWindow {
  var buckets: [ActivityBucket]
  var current: DateInterval
  var previous: DateInterval
  var currentRange: String
  var previousRange: String
}

private func activityWindow(_ period: ActivityPeriod, now: Date, calendar: Calendar) -> ActivityWindow {
  let buckets = activityBuckets(period, now: now, calendar: calendar)
  let formatter = ActivityFormatter(calendar: calendar)
  let current = DateInterval(start: buckets[0].current.start, end: buckets[buckets.count - 1].current.end)
  let previous = DateInterval(start: buckets[0].previous.start, end: buckets[buckets.count - 1].previous.end)
  // The end is the exclusive midnight, so the last day shown is the day before it.
  func rangeText(_ interval: DateInterval) -> String {
    formatter.range(from: interval.start, through: calendar.date(byAdding: .day, value: -1, to: interval.end)!)
  }
  return ActivityWindow(
    buckets: buckets, current: current, previous: previous, currentRange: rangeText(current),
    previousRange: rangeText(previous))
}

extension DateInterval {
  // DateInterval.contains includes the end, which would count a midnight event in two days.
  func containsHalfOpen(_ date: Date) -> Bool { date >= start && date < end }
}

// Formats dates with the calendar's locale and time zone, so tests can pin both.
struct ActivityFormatter {
  let calendar: Calendar

  private func formatter(_ template: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = calendar.locale ?? .current
    formatter.timeZone = calendar.timeZone
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter
  }

  func hour(_ date: Date) -> String { formatter("j").string(from: date) }
  func time(_ date: Date) -> String { formatter("jmm").string(from: date) }
  func weekday(_ date: Date) -> String { formatter("EEE").string(from: date) }
  func monthDay(_ date: Date) -> String { formatter("MMMd").string(from: date) }

  // "Dec 11", "Dec 5–11", "Nov 28 – Dec 4". A locale that puts the day first gets "5–11 Dec".
  func range(from firstDay: Date, through lastDay: Date) -> String {
    if calendar.isDate(firstDay, inSameDayAs: lastDay) { return monthDay(firstDay) }
    if calendar.isDate(firstDay, equalTo: lastDay, toGranularity: .month) {
      let dayFormatter = formatter("d")
      guard formatter("MMMd").dateFormat.hasPrefix("d") else {
        return "\(monthDay(firstDay))–\(dayFormatter.string(from: lastDay))"
      }
      return "\(dayFormatter.string(from: firstDay))–\(monthDay(lastDay))"
    }
    return "\(monthDay(firstDay)) – \(monthDay(lastDay))"
  }
}
