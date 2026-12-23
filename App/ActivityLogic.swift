import AppKit
import Core

// The case order is the navigation depth, used for forward and back transitions.
enum PanelMode: Int {
  case queue, activity, recap, recapImage, highlights

  var title: String {
    switch self {
    case .queue: "Queue"
    case .activity: "Activity"
    case .recap: "Recap"
    case .recapImage: "Share image"
    case .highlights: "Highlights"
    }
  }

  var back: PanelMode {
    switch self {
    case .queue, .activity: .queue
    case .recap: .activity
    case .recapImage: .recap
    case .highlights: .recapImage
    }
  }
}

// Esc clears the bucket filter first, then goes back one screen. On the queue it keeps its queue meaning.
func escapeOutcome(mode: PanelMode, bucketIndex: Int?) -> (mode: PanelMode, bucketIndex: Int?) {
  if mode == .activity, bucketIndex != nil { return (.activity, nil) }
  return (mode.back, bucketIndex)
}

// The chart's top line and the step between grid lines: about four lines, at least 2 high.
func activityChartScale(highestCount: Int) -> (step: Int, top: Int) {
  let high = max(2, highestCount)
  let step = Int((Double(high) / 4).rounded(.up))
  return (step, Int((Double(high) / Double(step)).rounded(.up)) * step)
}

// The text a metric button shows: a dash when the source did not load, a plus when the count is a lower bound.
func activityCountText(_ count: Int?, status: ActivitySourceStatus) -> String {
  guard let count else { return "–" }
  return status == .partial ? "\(count)+" : "\(count)"
}

func activityUnavailableMessage(_ source: ActivitySource, failure: SourceFailure) -> String {
  switch failure {
  case .notConfigured: "\(source.name) is not set up."
  case .authentication: "\(source.name) sign-in expired."
  case .network: "Can’t reach \(source.name)."
  case .unexpected: "\(source.name) did not load."
  }
}

func writeRecap(_ text: String, to pasteboard: NSPasteboard) {
  pasteboard.clearContents()
  pasteboard.setString(text, forType: .string)
}

// What a screen reader says for a count, so an incomplete count is never read as exact.
func activitySpokenCount(_ count: Int?, status: ActivitySourceStatus) -> String {
  guard let count, !isUnavailable(status) else { return "unavailable" }
  return status == .partial ? "at least \(count)" : "\(count)"
}

// An empty list proves there is nothing only when every result loaded.
func activityEmptyText(_ metric: ActivityMetric, status: ActivitySourceStatus) -> String {
  status == .partial
    ? "No \(metric.lowercasedLabel) found. Some results are missing." : "No \(metric.lowercasedLabel) in this interval."
}

func activityItemCountText(_ count: Int, status: ActivitySourceStatus) -> String {
  count == 1 && status != .partial ? "1 item" : "\(activityCountText(count, status: status)) items"
}
