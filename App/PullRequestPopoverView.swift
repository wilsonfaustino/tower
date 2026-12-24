import Core
import SwiftUI

struct PullRequestPopoverView: View {
  let details: PullRequestDetails
  let strip: StatusStrip?
  let open: () -> Void
  let copyLink: () -> Void
  let isPinned: Bool
  @State private var isShowingCopied = false
  @State private var copyEventCount = 0
  @AccessibilityFocusState private var isSummaryFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Metrics.popoverSpacing) {
      PullRequestSummary(details: details, strip: strip)
        .accessibilityFocused($isSummaryFocused)
      Divider()
      if isPinned {
        HStack(spacing: Theme.Spacing.s) {
          Spacer()
          Button(action: copy) {
            if isShowingCopied {
              Label("Copied", systemImage: "checkmark").labelStyle(.titleAndIcon)
            } else {
              Text("Copy link")
            }
          }
          Button("Open in browser", action: open).buttonStyle(.borderedProminent)
        }
      } else {
        Text("Press Space to pin")
          .font(Theme.Fonts.legend)
          .foregroundStyle(Theme.textSecondary)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
    }
    .padding(Theme.Metrics.popoverPadding)
    .frame(width: Theme.Metrics.popoverWidth)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel).strokeBorder(Theme.cardStroke))
    .onChange(of: isPinned, initial: true) { isSummaryFocused = isPinned }
    // Each copy cancels the previous task, so the 1.5 s feedback restarts.
    .task(id: copyEventCount) {
      guard isShowingCopied else { return }
      guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
      isShowingCopied = false
    }
  }

  private func copy() {
    copyLink()
    isShowingCopied = true
    copyEventCount += 1
  }
}

// Keep review decisions independent of CI. An approved PR can still have running checks.
struct CheckIndicator: Equatable {
  let symbol: String
  let variant: BadgeVariant
  let text: String

  init?(_ details: PullRequestDetails) {
    switch details.checkState {
    case .success:
      symbol = PanelSymbol.approvalGiven.rawValue
      variant = .ready
      text = "Checks passed"
    case .failure, .error:
      symbol = RowSymbol.failing.rawValue
      variant = .failing
      switch details.failedCheckCount {
      case 0: text = "Checks failed"
      case 1: text = "1 check failed"
      default: text = "\(details.failedCheckCount) checks failed"
      }
    case .pending, .expected:
      symbol = PanelSymbol.approvalMissing.rawValue
      variant = .urgent
      text = "Checks running"
    case nil: return nil
    }
  }
}

struct PullRequestSummary: View {
  let details: PullRequestDetails
  let strip: StatusStrip?

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Metrics.popoverSpacing) {
      HStack(spacing: Theme.Spacing.xs) {
        Text(details.author).fontWeight(.semibold)
        Text("· \(details.repository) \(details.reference)")
          .foregroundStyle(Theme.textSecondary).truncationMode(.middle)
        Spacer(minLength: 0)
        if details.isDraft { TagChipView(tag: "Draft", isSelected: false).fixedSize() }
      }
      .font(Theme.Fonts.rowMeta)
      .lineLimit(1)
      Text(details.title)
        .font(Theme.Fonts.popoverTitle)
        .lineLimit(4)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        switch details.reviewDecision {
        case .approved:
          status(PanelSymbol.clearSkies.rawValue, .ready, "Approved")
        case .changesRequested:
          status(SettingsSymbol.failed.rawValue, .urgent, "Changes requested")
        case .reviewRequired:
          status(RowSymbol.review.rawValue, .neutral, "Review required")
        case nil: EmptyView()
        }
        if let check = CheckIndicator(details) {
          status(check.symbol, check.variant, check.text)
        }
        if let approvals = strip?.approvals {
          let symbol: PanelSymbol = approvals.given < approvals.required ? .approvalMissing : .approvalGiven
          status(symbol.rawValue, .neutral, approvals.summary)
        }
        if let threads = strip?.threads {
          status(PanelSymbol.threads.rawValue, .neutral, threads.summary)
        }
      }
      .font(Theme.Fonts.rowTitle)
      HStack(spacing: Theme.Spacing.s) {
        HStack(spacing: Theme.Spacing.xs) {
          Text(details.additionsText()).foregroundStyle(Theme.statusText(.ready))
          Text(details.deletionsText()).foregroundStyle(Theme.statusText(.failing))
        }
        .font(Theme.Fonts.rowTitle.weight(.semibold).monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(details.diffAccessibilityPhrase)
        Spacer()
        TimelineView(.periodic(from: .now, by: 30)) { context in
          let age = shortAge(from: details.updatedAt, now: context.date)
          Text(age == "now" ? "Updated just now" : "Updated \(age) ago")
            .font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary)
        }
      }
    }
    .foregroundStyle(Theme.textPrimary)
    .accessibilityElement(children: .combine)
  }

  private func status(_ symbol: String, _ variant: BadgeVariant, _ text: String) -> some View {
    HStack(spacing: Theme.Spacing.s) {
      Image(symbol)
        .foregroundStyle(Theme.statusText(variant))
        .frame(width: Theme.Metrics.symbolSize)
        .accessibilityHidden(true)
      Text(text)
    }
  }
}
