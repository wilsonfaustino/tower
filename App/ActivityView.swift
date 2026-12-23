import AppKit
import Core
import SwiftUI

struct ActivityView: View {
  let store: ActivityStore
  @Binding var mode: PanelMode
  @Binding var period: ActivityPeriod
  @Binding var metric: ActivityMetric
  let open: (URL) -> Void
  @State private var bucketIndex: Int?
  @State private var highlights: [ActivityPeriod: RecapHighlights] = [:]
  @State private var hasCopied = false
  @State private var copyResetTask: Task<Void, Never>?
  @FocusState private var isFocused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let plotHeight: CGFloat = 96

  var body: some View {
    TimelineView(.everyMinute) { context in
      let snapshot = store.snapshot ?? ActivitySnapshot(events: [])
      let report = activityReport(
        snapshot, period: period, metric: metric, bucketIndex: bucketIndex, now: context.date, calendar: .current)
      let recap = mode == .recap ? recapText(snapshot, period: period, now: context.date, calendar: .current) : ""
      VStack(alignment: .leading, spacing: 0) {
        if mode != .highlights {
          header(recap: recap)
          periodRow(range: report.currentRange)
        }
        if store.snapshot == nil {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mode == .recap {
          recapBody(recap)
        } else if mode == .recapImage || mode == .highlights {
          imageBody(report, snapshot: snapshot)
        } else {
          dashboard(report, snapshot: snapshot)
        }
      }
    }
    .padding(.horizontal, Theme.Spacing.l)
    .padding(.bottom, Theme.Spacing.m)
    .frame(width: Theme.Metrics.panelWidth, height: Theme.Metrics.panelMaxHeight, alignment: .top)
    .task { await store.load() }
    .focusable()
    .focusEffectDisabled()
    .focused($isFocused)
    // Reclaim focus from the queue or a highlight text field after switching screens.
    .onChange(of: mode, initial: true) { Task { @MainActor in isFocused = true } }
    .onChange(of: period) { bucketIndex = nil }
    .onChange(of: metric) { bucketIndex = nil }
    .onKeyPress(.escape) {
      (mode, bucketIndex) = escapeOutcome(mode: mode, bucketIndex: bucketIndex)
      return .handled
    }
  }

  @ViewBuilder private func imageBody(_ report: ActivityReport, snapshot: ActivitySnapshot) -> some View {
    let work = recapWork(snapshot, in: report.interval)
    let selection = highlights[period] ?? RecapHighlights()
    if mode == .highlights {
      RecapHighlightsView(work: work, draft: selection, cancel: { mode = .recapImage }) { draft in
        highlights[period] = draft
        mode = .recapImage
      }
    } else {
      RecapImageView(recap: RecapImage(report: report, snapshot: snapshot, highlights: selection.lines(in: work))) {
        mode = .highlights
      }
    }
  }

  private func header(recap: String) -> some View {
    ZStack {
      Text(mode.title).font(Theme.Fonts.panelTitle).foregroundStyle(Theme.textPrimary)
      HStack {
        Button { mode = mode.back } label: {
          Label(mode.back.title, image: PanelSymbol.back.rawValue)
        }
        .help("Back to \(mode.back.title)")
        Spacer()
        if mode == .recap {
          Button { mode = .recapImage } label: { Label("Image", systemImage: "photo") }
            .disabled(store.snapshot == nil)
            .help("Preview a shareable image of this period")
          Button {
            copy(recap)
          } label: {
            Label(hasCopied ? "Copied" : "Copy", image: hasCopied ? PanelSymbol.copied.rawValue : PanelSymbol.copy.rawValue)
          }
          .disabled(store.snapshot == nil)
          .help("Copy the recap as plain text")
        } else if mode == .activity {
          Button { mode = .recap } label: { Label("Recap", image: PanelSymbol.recap.rawValue) }
            .help("Show a text recap of this period")
        }
      }
      .buttonStyle(.borderless)
    }
    .padding(.vertical, Theme.Spacing.m)
  }

  private func periodRow(range: String) -> some View {
    HStack(spacing: Theme.Spacing.s) {
      Label(range, image: PanelSymbol.calendar.rawValue)
        .font(Theme.Fonts.section)
        .foregroundStyle(Theme.textPrimary)
      Spacer()
      Picker("Period", selection: $period) {
        ForEach(ActivityPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
    }
    .padding(.bottom, Theme.Spacing.m)
  }

  @ViewBuilder private func dashboard(_ report: ActivityReport, snapshot: ActivitySnapshot) -> some View {
    metricButtons(report, snapshot: snapshot)
    legend(report, status: snapshot.status(of: metric))
    plot(report, status: snapshot.status(of: metric))
    Divider()
    HStack {
      Text(listTitle(report)).font(Theme.Fonts.section).foregroundStyle(Theme.textPrimary).lineLimit(1)
      Spacer()
      if report.bucketIndex != nil {
        Button("Show all") { bucketIndex = nil }.buttonStyle(.borderless)
      } else if !isUnavailable(snapshot.status(of: metric)) {
        Text(activityItemCountText(report.items.count, status: snapshot.status(of: metric)))
          .font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary)
      }
    }
    .padding(.vertical, Theme.Spacing.s)
    .accessibilityElement(children: .combine)
    itemList(report, status: snapshot.status(of: metric))
  }

  private func listTitle(_ report: ActivityReport) -> String {
    guard let bucketIndex = report.bucketIndex else { return metric.listTitle }
    return "\(metric.listTitle) · \(report.bars[bucketIndex].bucket.detail)"
  }

  private func metricButtons(_ report: ActivityReport, snapshot: ActivitySnapshot) -> some View {
    HStack(spacing: Theme.Spacing.xxs) {
      ForEach(ActivityMetric.allCases, id: \.self) { eachMetric in
        let isSelected = eachMetric == metric
        let countText = activityCountText(report.totals[eachMetric] ?? nil, status: snapshot.status(of: eachMetric))
        Button { metric = eachMetric } label: {
          VStack(spacing: Theme.Spacing.xxs) {
            Text(countText).font(.title2.weight(.semibold).monospacedDigit())
              .foregroundStyle(isSelected ? Color.accentColor : Theme.textPrimary)
            Text(eachMetric.label).font(Theme.Fonts.legend)
              .foregroundStyle(isSelected ? Color.accentColor : Theme.textSecondary)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, Theme.Spacing.s)
          .background(
            RoundedRectangle(cornerRadius: Theme.Radius.row)
              .fill(isSelected ? Color.accentColor.opacity(0.14) : .clear)
              .strokeBorder(isSelected ? Color.accentColor.opacity(0.4) : .clear))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          "\(activitySpokenCount(report.totals[eachMetric] ?? nil, status: snapshot.status(of: eachMetric))) \(eachMetric.lowercasedLabel)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      }
    }
    .padding(.bottom, Theme.Spacing.m)
  }

  private func legend(_ report: ActivityReport, status: ActivitySourceStatus) -> some View {
    let isAvailable = !isUnavailable(status)
    return HStack {
      legendKey(
        color: Color.accentColor, range: report.currentRange,
        total: activityCountText(isAvailable ? report.currentTotal : nil, status: status))
      Spacer()
      legendKey(
        color: Theme.previousBar, range: report.previousRange,
        total: activityCountText(isAvailable ? report.previousTotal : nil, status: status))
    }
    .font(Theme.Fonts.legend)
    .foregroundStyle(Theme.textSecondary)
    .padding(.bottom, Theme.Spacing.m)
  }

  private func legendKey(color: Color, range: String, total: String) -> some View {
    HStack(spacing: Theme.Spacing.xs) {
      RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
      Text("\(range) · \(Text(total).fontWeight(.semibold).foregroundStyle(Theme.textPrimary))")
    }
  }

  private func plot(_ report: ActivityReport, status: ActivitySourceStatus) -> some View {
    let scale = activityChartScale(highestCount: report.bars.map { max($0.currentCount, $0.previousCount) }.max() ?? 0)
    let barLabelHeight: CGFloat = 18
    return HStack(alignment: .top, spacing: Theme.Spacing.xs) {
      ZStack(alignment: .topTrailing) {
        ForEach(Array(stride(from: 0, through: scale.top, by: scale.step)), id: \.self) { value in
          Text("\(value)").font(.caption2.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            .offset(y: Self.plotHeight * (1 - CGFloat(value) / CGFloat(scale.top)) - 7)
        }
      }
      .frame(width: 18, height: Self.plotHeight, alignment: .topTrailing)
      .accessibilityHidden(true)
      HStack(spacing: Theme.Spacing.xxs) {
        ForEach(Array(report.bars.enumerated()), id: \.offset) { index, bar in
          barButton(bar, index: index, top: scale.top, labelHeight: barLabelHeight, status: status)
        }
      }
      .background(alignment: .top) {
        ZStack(alignment: .top) {
          ForEach(Array(stride(from: 0, through: scale.top, by: scale.step)), id: \.self) { value in
            Rectangle().fill(Theme.cardStroke).frame(height: 1)
              .offset(y: Self.plotHeight * (1 - CGFloat(value) / CGFloat(scale.top)))
          }
        }
        .frame(height: Self.plotHeight, alignment: .top)
        .accessibilityHidden(true)
      }
    }
    .padding(.bottom, Theme.Spacing.m)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(metric.listTitle) per \(bucketWord)")
  }

  private var bucketWord: String {
    switch period {
    case .today: "four hours"
    case .sevenDays: "day"
    case .thirtyDays: "five days"
    }
  }

  private func barButton(
    _ bar: ActivityReport.Bar, index: Int, top: Int, labelHeight: CGFloat, status: ActivitySourceStatus
  ) -> some View {
    let isSelected = bucketIndex == index
    return Button {
      bucketIndex = isSelected ? nil : index
    } label: {
      VStack(spacing: 0) {
        HStack(alignment: .bottom, spacing: 3) {
          barShape(count: bar.currentCount, top: top, fill: Color.accentColor)
          barShape(count: bar.previousCount, top: top, fill: Theme.previousBar)
        }
        .frame(maxWidth: .infinity, minHeight: Self.plotHeight, maxHeight: Self.plotHeight, alignment: .bottom)
        Text(bar.bucket.label).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
          .foregroundStyle(isSelected ? Color.accentColor : Theme.textSecondary)
          .fontWeight(isSelected ? .semibold : .regular)
          .frame(height: labelHeight)
      }
      .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? Color.accentColor.opacity(0.12) : .clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(bar.bucket.detail)
    .accessibilityLabel(
      "\(bar.bucket.detail), \(activitySpokenCount(bar.currentCount, status: status)) \(metric.lowercasedLabel), "
        + "\(activitySpokenCount(bar.previousCount, status: status)) previously")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func barShape(count: Int, top: Int, fill: Color) -> some View {
    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
      .fill(fill)
      .frame(width: 12, height: max(Self.plotHeight * CGFloat(count) / CGFloat(top), 0))
      .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.duration), value: metric)
  }

  @ViewBuilder private func itemList(_ report: ActivityReport, status: ActivitySourceStatus) -> some View {
    if case .unavailable(let failure) = status {
      VStack(spacing: Theme.Spacing.s) {
        Text(activityUnavailableMessage(metric.source, failure: failure))
          .font(Theme.Fonts.stateBody).foregroundStyle(Theme.textSecondary)
        if failure != .notConfigured {
          Button("Try again") { Task { await store.load(force: true) } }
            .disabled(store.isLoading)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if report.items.isEmpty {
      Text(activityEmptyText(metric, status: status))
        .font(Theme.Fonts.stateBody).foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(report.items) { item in
            itemRow(item)
            if item.id != report.items.last?.id { Divider() }
          }
        }
        .background(OverlayScroller())
      }
    }
  }

  private func itemRow(_ item: ActivityReport.Item) -> some View {
    Button { open(item.event.url) } label: {
      HStack(spacing: Theme.Spacing.s) {
        Image(metricSymbol.rawValue).foregroundStyle(Theme.textSecondary).frame(width: Theme.Metrics.iconColumn)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
          Text(item.event.title).font(Theme.Fonts.rowTitle).foregroundStyle(Theme.textPrimary).lineLimit(1)
            .truncationMode(.tail)
          Text(item.meta).font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
        Spacer(minLength: Theme.Spacing.s)
        Text(item.when).font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary)
      }
      .frame(minHeight: Theme.Metrics.rowMinHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(item.event.title)
  }

  private var metricSymbol: RowSymbol {
    switch metric {
    case .merged: .merge
    case .opened: .pullRequest
    case .reviewed: .review
    case .ticketsDone: .task
    }
  }

  private func recapBody(_ text: String) -> some View {
    ScrollView {
      Text(text)
        .font(Theme.Fonts.rowTitle)
        .lineSpacing(4)
        .foregroundStyle(Theme.textPrimary)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.m)
    }
    .background(RoundedRectangle(cornerRadius: Theme.Radius.banner).fill(Theme.cardFill))
  }

  private func copy(_ text: String) {
    writeRecap(text, to: .general)
    hasCopied = true
    AccessibilityNotification.Announcement("Recap copied").post()
    copyResetTask?.cancel()
    copyResetTask = Task {
      guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
      hasCopied = false
    }
  }
}
