import AppKit
import Core
import SwiftUI

// The update row's controls in the popover and in Settings > About. Download is never disabled.
// After a failed or empty update, UpdateStatusRow shows the status and Copy brew command on a second line.
struct UpdateControls: View {
  let appUpdater: AppUpdater

  var body: some View {
    HStack(spacing: Theme.Spacing.s) {
      switch appUpdater.state {
      case .unknown, .preparing:
        progress("Checking Homebrew...")
      case .inconclusive, .unavailable:
        downloadButton
      case .ready, .failed, .noNewVersion:
        updateButton
      case .checking:
        progress("Checking Homebrew...")
      case .updating:
        progress("Updating...")
      }
    }
    .controlSize(.small)
    .task { await appUpdater.prepareIfNeeded() }
  }

  private var updateButton: some View {
    Button("Update") {
      Task { await appUpdater.update() }
    }
  }

  // Homebrew did not install this copy, or brew did not answer, so a brew command may not update it.
  private var downloadButton: some View {
    Button("Download") {
      NSWorkspace.shared.open(ReleaseCheck.latestReleasePageURL)
    }
    .help(ReleaseCheck.latestReleasePageURL.absoluteString)
  }

  private func progress(_ text: String) -> some View {
    HStack(spacing: Theme.Spacing.s) {
      ProgressView()
        .controlSize(.small)
      Text(text)
    }
  }
}

// The second line under the update row. Empty unless the last update failed or found no new version.
struct UpdateStatusRow: View {
  let appUpdater: AppUpdater

  var body: some View {
    if let statusMessage = appUpdater.statusMessage, let upgradeCommand = appUpdater.upgradeCommand {
      HStack(spacing: Theme.Spacing.s) {
        Text(statusMessage)
          .font(Theme.Fonts.rowMeta)
          .foregroundStyle(appUpdater.state == .failed ? AnyShapeStyle(.orange) : AnyShapeStyle(Theme.textSecondary))
        Spacer()
        CopyBrewCommandButton(command: upgradeCommand)
          .controlSize(.small)
      }
    }
  }
}

private struct CopyBrewCommandButton: View {
  let command: String

  var body: some View {
    Button("Copy brew command") {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(command, forType: .string)
    }
    .help(command)
  }
}
