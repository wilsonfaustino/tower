import AppKit
import Core
import SwiftUI

// The queue keeps keyboard focus, even when the preview is pinned. A hover
// preview is read-only, so clicking a row still opens it with one click.
struct PullRequestPreview: NSViewRepresentable {
  let card: PullRequestPopoverView
  let rowFrame: CGRect

  func makeNSView(context _: Context) -> Anchor { Anchor() }

  func updateNSView(_ anchor: Anchor, context _: Context) {
    anchor.update(card, rowFrame: rowFrame)
  }

  static func dismantleNSView(_ anchor: Anchor, coordinator _: ()) {
    anchor.hide()
  }

  // The card is attached to a nonactivating panel. Both buttons should work
  // on the first click while another application is frontmost.
  private final class CardHost: NSHostingView<PullRequestPopoverView> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
  }

  final class Anchor: NSView {
    private var preview: NSPanel?
    private var content: NSHostingView<PullRequestPopoverView>?
    private var rowFrame: CGRect = .zero

    func update(_ card: PullRequestPopoverView, rowFrame: CGRect) {
      self.rowFrame = rowFrame
      if let content {
        content.rootView = card
      } else {
        content = CardHost(rootView: card)
      }
      needsLayout = true
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window == nil { hide() } else { needsLayout = true }
    }

    override func layout() {
      super.layout()
      guard let window, let screen = window.screen, let content, !rowFrame.isEmpty else { return }
      let child = preview ?? makePanel()
      child.ignoresMouseEvents = !content.rootView.isPinned
      child.setAccessibilityElement(content.rootView.isPinned)
      if child.contentView !== content { child.contentView = content }
      // SwiftUI's global frame starts at the top of the hosting view. It updates
      // as the list scrolls, even when the row keeps the same local bounds.
      let row = NSRect(
        x: window.frame.minX + rowFrame.minX, y: window.frame.maxY - rowFrame.maxY,
        width: rowFrame.width, height: rowFrame.height)
      let frame = previewFrame(
        row: row, panel: window.frame, size: content.fittingSize, screen: screen.visibleFrame)
      child.setFrame(frame, display: true)
      if child.parent == nil { window.addChildWindow(child, ordered: .above) }
      preview = child
    }

    private func makePanel() -> NSPanel {
      let panel = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = true
      panel.hidesOnDeactivate = false
      panel.isReleasedWhenClosed = false
      panel.level = .popUpMenu
      panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
      return panel
    }

    func hide() {
      guard let preview else { return }
      preview.parent?.removeChildWindow(preview)
      preview.orderOut(nil)
      self.preview = nil
    }
  }
}

// Prefer the left of the menu bar panel, flipping to the right near the screen edge.
func previewFrame(row: NSRect, panel: NSRect, size: NSSize, screen: NSRect) -> NSRect {
  let left = panel.minX - size.width - Theme.Spacing.s
  let right = panel.maxX + Theme.Spacing.s
  var x = left >= screen.minX ? left : right
  var y = row.midY - size.height / 2
  if x + size.width > screen.maxX {
    // Neither side fits. Leave the target row visible on small displays.
    x = panel.midX - size.width / 2
    let below = row.minY - screen.minY
    let above = screen.maxY - row.maxY
    y = below >= above ? row.minY - Theme.Spacing.s - size.height : row.maxY + Theme.Spacing.s
  }
  x = max(screen.minX, min(x, screen.maxX - size.width))
  y = max(screen.minY, min(y, screen.maxY - size.height))
  return NSRect(origin: NSPoint(x: x, y: y), size: size)
}
