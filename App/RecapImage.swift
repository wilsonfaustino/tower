import AppKit
import Core
import SwiftUI

struct RecapHighlights {
  static let limit = 3
  static let characterLimit = 42
  private(set) var edits: [String: String] = [:]

  var canFinish: Bool {
    edits.values.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= Self.characterLimit }
  }

  mutating func select(_ item: RecapWork, selected: Bool) {
    if !selected {
      edits[item.id] = nil
    } else if edits.count < Self.limit {
      edits[item.id] = Self.suggestedText(item)
    }
  }

  // Only strip known keys and explicit references. An arbitrary word and number like UTF-8 may be meaningful.
  private static func suggestedText(_ item: RecapWork) -> String {
    var title = item.event.title
    let keys = item.event.metric == .ticketsDone ? [item.event.reference] : item.linkedReferences
    for key in keys {
      let escaped = NSRegularExpression.escapedPattern(for: key)
      title = title.replacingOccurrences(of: #"(?i)\b"# + escaped + #"\b"#, with: "", options: .regularExpression)
    }
    return title
      .replacingOccurrences(of: #"(?i)\[[A-Z][A-Z0-9_]+-\d+\]|#\d+\b"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"\[\s*\]|\(\s*\)|^\s*[:–-]\s*"#, with: "", options: .regularExpression)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  mutating func edit(_ id: String, text: String) {
    guard edits[id] != nil else { return }
    edits[id] = text.components(separatedBy: .newlines).joined(separator: " ")
  }

  // Ignore work that has fallen outside the period while the panel was open.
  func lines(in work: [RecapWork]) -> [String] {
    work.compactMap { edits[$0.id]?.trimmingCharacters(in: .whitespacesAndNewlines) }
  }
}

// Only these display strings reach the renderer. The text recap and its references stay separate.
struct RecapImage: Equatable {
  struct Stat: Equatable {
    let value: String
    let label: String
    let spoken: String
  }

  let dates: String
  let stats: [Stat]
  let highlights: [String]

  init(report: ActivityReport, snapshot: ActivitySnapshot, highlights: [String], calendar: Calendar = .current) {
    let formatter = DateIntervalFormatter()
    formatter.locale = calendar.locale ?? .current
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateTemplate = "yMMMd"
    dates = formatter.string(from: report.interval.start, to: report.interval.end.addingTimeInterval(-1))
    stats = ActivityMetric.allCases.map { metric in
      let status = snapshot.status(of: metric)
      let count = report.totals[metric] ?? nil
      let label = count == 1 && status == .complete ? metric.singularLabel : metric.label
      return Stat(
        value: activityCountText(count, status: status), label: label,
        spoken: "\(label), \(activitySpokenCount(count, status: status))")
    }
    self.highlights = highlights
  }

  var accessibilityLabel: String {
    (["My impact", dates] + stats.map(\.spoken) + highlights).joined(separator: ". ")
  }

  @MainActor func render() -> CGImage? {
    let renderer = ImageRenderer(content: ImpactCard(recap: self))
    renderer.scale = 1
    renderer.isOpaque = true
    return renderer.cgImage
  }
}

// Draw at export size regardless of the screen scale. The preview scales down this same bitmap.
private struct ImpactCard: View {
  let recap: RecapImage

  var body: some View {
    VStack(spacing: 0) {
      Image("ImpactSky")
        .resizable()
        .frame(width: 1200, height: 430)
        .overlay(alignment: .topLeading) {
          Text(recap.dates)
            .font(.system(size: 46, weight: .medium))
            .foregroundStyle(Color(nsColor: Theme.hex(0xD9E5FF)))
            .frame(width: 670, alignment: .leading)
            .padding(.leading, 70).padding(.top, 262)
        }
      HStack(spacing: 0) {
        ForEach(recap.stats.indices, id: \.self) { index in
          let stat = recap.stats[index]
          VStack(spacing: 0) {
            Text(stat.value).font(.system(size: 89, weight: .semibold))
            Text(stat.label).font(.system(size: 36, weight: .medium))
              .foregroundStyle(Color(nsColor: Theme.hex(0xC4D3EF)))
          }
          .frame(width: 254).padding(.horizontal, 12)
          .overlay(alignment: .leading) {
            if index > 0 { Rectangle().fill(Color.white.opacity(0.14)).frame(width: 2, height: 110) }
          }
        }
      }
      .frame(height: 200)
      if !recap.highlights.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          Rectangle().fill(Color.white.opacity(0.14)).frame(height: 2)
          Text("HIGHLIGHTS").font(.system(size: 32, weight: .semibold)).tracking(3.5)
            .foregroundStyle(Color(nsColor: Theme.hex(0x97B7F8)))
            .frame(height: 83)
          ForEach(recap.highlights.indices, id: \.self) { index in
            HStack(spacing: 24) {
              Image(systemName: "checkmark").font(.system(size: 38, weight: .semibold))
                .foregroundStyle(Color(nsColor: Theme.hex(0xFFBE68)))
              Text(recap.highlights[index]).font(.system(size: 42, weight: .medium))
            }
            .frame(height: 70)
          }
        }
        .frame(width: 1060)
        .padding(.bottom, 35)
      } else {
        Spacer().frame(height: 10)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.45)
    .foregroundStyle(.white)
    .background(Color(nsColor: Theme.hex(0x0B162F)))
    .environment(\.layoutDirection, .leftToRight)
  }
}

func recapPNG(_ image: CGImage) -> Data? {
  NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

func copyRecapPNG(_ data: Data, to pasteboard: NSPasteboard) -> Bool {
  pasteboard.clearContents()
  return pasteboard.setData(data, forType: .png)
}
