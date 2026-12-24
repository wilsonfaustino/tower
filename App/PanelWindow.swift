import AppKit
import Core
import SwiftUI

// Borderless panels refuse key status by default, and the row keyboard handlers need it.
final class PanelWindow: NSPanel {
  var onCancel: (() -> Void)?

  init() {
    super.init(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    isFloatingPanel = true
    level = .popUpMenu
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
  }

  override var canBecomeKey: Bool { true }

  override func cancelOperation(_ sender: Any?) {
    onCancel?()
  }
}

// Tie the monitor to the current queue's AppKit view. The panel is reused, so
// a handler from a previous opening must never act on its old selection.
struct QueueInputView: NSViewRepresentable {
  let dismiss: () -> Void
  let scroll: () -> Void
  let swipe: (NSEvent.Phase, CGSize, Bool) -> Bool

  func makeNSView(context _: Context) -> InputView { InputView() }
  func updateNSView(_ view: InputView, context _: Context) { view.input = self }

  static func dismantleNSView(_ view: InputView, coordinator _: ()) {
    view.stop()
    view.input = nil
  }

  final class InputView: NSView {
    var input: QueueInputView?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
        let handled = MainActor.assumeIsolated { self?.handle(event) == true }
        return handled ? nil : event
      }
    }

    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }

    func handle(_ event: NSEvent) -> Bool {
      guard let window, event.window === window, let input else { return false }
      if event.type == .keyDown {
        // SwiftUI's .delete can miss Command-Delete in a nonactivating panel.
        guard event.keyCode == KeyCode.delete, keyModifiers(from: event.modifierFlags) == .command else { return false }
        if !event.isARepeat { input.dismiss() }
        return true
      }
      guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
      let delta = CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)
      if abs(delta.height) > abs(delta.width) { input.scroll() }
      return input.swipe(event.phase, delta, event.isDirectionInvertedFromDevice)
    }
  }
}
