import AppKit
import Core
import Testing

@testable import Tower

struct RecapImageTests {
  private let now = isoDate("2026-01-02T15:00:00Z")
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US")
    calendar.timeZone = .gmt
    return calendar
  }

  private func report(_ snapshot: ActivitySnapshot, period: ActivityPeriod = .sevenDays) -> ActivityReport {
    activityReport(snapshot, period: period, metric: .merged, bucketIndex: 0, now: now, calendar: calendar)
  }

  @Test func onlySelectedWorkAppearsAndTextKeepsItsOriginalReferences() throws {
    let merged = ActivityEvent(
      metric: .merged, title: "[DEMO-42] Export UTF-8 logs (CSV) (#21)", reference: "private #21",
      url: URL(string: "https://example.com/private/21")!, date: now.addingTimeInterval(-86400))
    let ticket = ActivityEvent(
      metric: .ticketsDone, title: "Logs", reference: "DEMO-42", url: URL(string: "https://example.com/42")!, date: now)
    let snapshot = ActivitySnapshot(events: [merged, ticket])
    let report = report(snapshot)
    let work = recapWork(snapshot, in: report.interval)
    #expect(work.map(\.id) == [merged.id])
    #expect(report.items.isEmpty)
    var selection = RecapHighlights()
    #expect(selection.lines(in: work).isEmpty)
    selection.select(try #require(work.first), selected: true)
    #expect(selection.lines(in: work) == ["Export UTF-8 logs (CSV)"])
    selection.edit(merged.id, text: "Made logs searchable")
    let image = RecapImage(report: report, snapshot: snapshot, highlights: selection.lines(in: work), calendar: calendar)
    #expect(image.dates.contains("2025") && image.dates.contains("2026"))
    #expect(image.stats.map(\.value) == ["1", "0", "0", "1"])
    #expect(image.stats.first?.label == "PR merged")
    #expect(image.highlights == ["Made logs searchable"])
    #expect(!image.accessibilityLabel.contains("private") && !image.accessibilityLabel.contains("DEMO"))
    let text = recapText(snapshot, period: .sevenDays, now: now, calendar: calendar)
    #expect(text.contains("[DEMO-42] Export UTF-8 logs (CSV) (#21) (private #21, DEMO-42)"))
    #expect(!text.contains("searchable"))
    let today = self.report(snapshot, period: .today)
    #expect(selection.lines(in: recapWork(snapshot, in: today.interval)).isEmpty)
  }

  @Test func draftRequiresUpToThreeShortNonemptyLines() throws {
    let snapshot = DemoScenario(name: .typical, now: now).activity
    let work = recapWork(snapshot, in: report(snapshot, period: .thirtyDays).interval)
    let first = try #require(work.first)
    var draft = RecapHighlights()
    for item in work { draft.select(item, selected: true) }
    #expect(draft.edits.count == 3)
    draft.edit(first.id, text: "  ")
    #expect(!draft.canFinish)
    draft.edit(first.id, text: String(repeating: "x", count: 43))
    #expect(!draft.canFinish)
    draft.edit(first.id, text: "First\nline")
    #expect(draft.lines(in: work).first == "First line")
    #expect(draft.canFinish)
    draft.select(first, selected: false)
    #expect(draft.edits.count == 2)
    #expect(draft.edits[first.id] == nil)
  }

  @Test func incompleteCountsStayDistinctFromZero() {
    let snapshot = ActivitySnapshot(events: [], failures: [.jira: .network], partialMetrics: [.opened])
    let image = RecapImage(report: report(snapshot), snapshot: snapshot, highlights: [])
    #expect(image.stats.map(\.value) == ["0", "0+", "0", "–"])
    #expect(image.accessibilityLabel.contains("at least 0"))
    #expect(image.accessibilityLabel.contains("unavailable"))
  }

  @MainActor @Test(arguments: [0, 1, 2, 3])
  func clipboardContainsOnlyThePreviewPNG(count: Int) throws {
    let snapshot = ActivitySnapshot(events: [])
    let lines = Array(["One", "Two", "Three"].prefix(count))
    let recap = RecapImage(report: report(snapshot), snapshot: snapshot, highlights: lines)
    let export = RecapImageExport()
    export.update(recap)
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("TowerTests-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    writeRecap("Private text", to: pasteboard)
    export.copy(to: pasteboard)
    #expect(export.feedback == "Image copied.")
    #expect(pasteboard.string(forType: .string) == nil)
    let data = try #require(pasteboard.data(forType: .png))
    let png = try #require(NSBitmapImageRep(data: data))
    #expect(png.pixelsWide == 1200)
    #expect(png.pixelsHigh == (count == 0 ? 640 : 750 + count * 70))
  }

  @MainActor @Test func saveUsesThePreviewFromBeforeTheSheetOpened() async throws {
    let snapshot = ActivitySnapshot(events: [])
    let report = report(snapshot)
    let export = RecapImageExport()
    export.update(RecapImage(report: report, snapshot: snapshot, highlights: ["Ship it"]))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
    defer { try? FileManager.default.removeItem(at: url) }
    try await export.save {
      export.update(RecapImage(report: report, snapshot: snapshot, highlights: []))
      return url
    }
    let saved = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
    #expect(saved.pixelsHigh == 820)
    #expect(export.preview?.height == 640)
    #expect(export.feedback == "Image saved.")
    export.clearFeedback()
    #expect(export.feedback == nil)
  }

  @MainActor @Test func cancelledAndFailedSavesDoNotReportSuccess() async throws {
    let snapshot = ActivitySnapshot(events: [])
    let export = RecapImageExport()
    export.update(RecapImage(report: report(snapshot), snapshot: snapshot, highlights: []))
    try await export.save { nil }
    #expect(export.feedback == nil)
    let missingDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    await #expect(throws: CocoaError.self) {
      try await export.save { missingDirectory.appendingPathComponent("recap.png") }
    }
    #expect(export.feedback == nil)
  }

  @MainActor @Test func missingPreviewKeepsTheClipboardAndSkipsTheSaveDialog() async throws {
    let export = RecapImageExport()
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("TowerTests-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    writeRecap("Original", to: pasteboard)
    export.copy(to: pasteboard)
    #expect(pasteboard.string(forType: .string) == "Original")
    #expect(export.feedback == "Couldn’t create the PNG.")
    try await export.save {
      Issue.record("A missing preview should not open the save sheet")
      return nil
    }
    let snapshot = ActivitySnapshot(events: [])
    export.update(RecapImage(report: report(snapshot), snapshot: snapshot, highlights: []))
    #expect(export.feedback == nil)
  }

  @Test func backButtonsFollowTheRecapHierarchy() {
    #expect(PanelMode.highlights.title == "Highlights")
    #expect(PanelMode.highlights.back.title == "Share image")
    #expect(PanelMode.recapImage.back.title == "Recap")
    #expect(PanelMode.recap.back.title == "Activity")
    #expect(PanelMode.activity.back.title == "Queue")
  }

  @Test func escapePreservesTheActivityFilterOnBothNewScreens() {
    #expect(escapeOutcome(mode: .highlights, bucketIndex: 2) == (.recapImage, 2))
    #expect(escapeOutcome(mode: .recapImage, bucketIndex: 2) == (.recap, 2))
  }
}
