import AppKit
import Testing

@testable import Tower

@MainActor struct SettingsTabViewControllerTests {
  @Test func opensOnTheRequestedTabWithOneTabPerArea() {
    let controller = SettingsTabViewController(store: makeSettingsStore(), updateChecker: makeOfflineUpdateChecker(), globalHotKey: GlobalHotKey(), initialTab: .jira) { _ in }
    #expect(controller.tabViewItems.map(\.label) == ["General", "Shortcuts", "GitHub", "Jira", "CircleCI", "About"])
    #expect(controller.selectedTabViewItemIndex == SettingsTab.allCases.firstIndex(of: .jira))
    _ = controller.view
    #expect(controller.selectedTabViewItemIndex == SettingsTab.allCases.firstIndex(of: .jira))
  }

  @Test func reportsTheSelectedTab() {
    var selectedTabs: [SettingsTab] = []
    let controller = SettingsTabViewController(store: makeSettingsStore(), updateChecker: makeOfflineUpdateChecker(), globalHotKey: GlobalHotKey(), initialTab: .general) { selectedTabs.append($0) }
    // The tab view reports a selection only after its view loads, as it does in the Settings window.
    _ = controller.view
    controller.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: .about)!
    #expect(selectedTabs.last == .about)
  }

  @Test func showSettingsWithATabSelectsItInTheOpenWindow() {
    let windowController = SettingsWindowController {
      SettingsTabViewController(store: makeSettingsStore(), updateChecker: makeOfflineUpdateChecker(), globalHotKey: GlobalHotKey(), initialTab: .general) { _ in }
    }
    let delegate = AppDelegate(settingsWindowController: windowController)
    delegate.showSettings()
    let controller = windowController.window?.contentViewController as? SettingsTabViewController
    #expect(controller?.selectedTabViewItemIndex == SettingsTab.allCases.firstIndex(of: .general))
    delegate.showSettings(tab: .shortcuts)
    #expect(windowController.window?.contentViewController === controller)
    #expect(controller?.selectedTabViewItemIndex == SettingsTab.allCases.firstIndex(of: .shortcuts))
    windowController.window?.close()
  }

  @Test func keepsTheWindowTitle() {
    let windowController = SettingsWindowController {
      SettingsTabViewController(store: makeSettingsStore(), updateChecker: makeOfflineUpdateChecker(), globalHotKey: GlobalHotKey(), initialTab: .circleci) { _ in }
    }
    windowController.show()
    #expect(windowController.window?.title == "Tower Settings")
    windowController.window?.close()
  }

  @Test(arguments: [false, true])
  func switchingBackKeepsTheOriginalSizeAndFade(reduceMotion: Bool) async throws {
    let controller = SettingsTabViewController(
      store: makeSettingsStore(), updateChecker: makeOfflineUpdateChecker(), globalHotKey: GlobalHotKey(),
      initialTab: .general, reduceMotion: { reduceMotion }
    ) { _ in }
    let settings = SettingsWindowController { controller }
    settings.show()
    let window = try #require(settings.window)
    defer { window.close() }

    // Both tabs must have been measured at different heights for the round trip to start a resize.
    let general = try await settledFrame(of: window)
    controller.select(.shortcuts)
    let original = try await settledFrame(of: window, differentFrom: general.height)

    controller.select(.general)
    if reduceMotion { #expect(window.frame.height == general.height) }
    let fade = try #require(controller.tabView.layer?.animation(forKey: "tabFade"))
    #expect(fade.duration == (reduceMotion ? Theme.Motion.reducedFadeDuration : Theme.Motion.duration))
    controller.select(.shortcuts)
    #expect(controller.tabView.layer?.animation(forKey: "tabFade") === fade)
    // The frame still matches immediately after selection. Give any stale resize time to run.
    let final = try await settledFrame(of: window)
    #expect(final == original)
  }

  private func settledFrame(of window: NSWindow, differentFrom previousHeight: CGFloat? = nil) async throws -> NSRect {
    let deadline = ContinuousClock.now + .seconds(3)
    var lastFrame = window.frame
    var unchangedSince = ContinuousClock.now
    while true {
      try #require(ContinuousClock.now < deadline, "Settings did not settle at a distinct size. Last frame: \(lastFrame)")
      try await Task.sleep(for: .milliseconds(20))
      let frame = window.frame
      if frame != lastFrame {
        lastFrame = frame
        unchangedSince = .now
      } else if frame.width == Theme.Metrics.settingsWidth, frame.height != previousHeight,
        ContinuousClock.now - unchangedSince >= .seconds(2 * Theme.Motion.duration)
      {
        return frame
      }
    }
  }
}

// A temporary cache and defaults, so the store never reads the real app data.
@MainActor private func makeSettingsStore() -> QueueStore {
  QueueStore(
    cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("tower-settings-\(UUID().uuidString)"),
    defaults: UserDefaults(suiteName: "tower-settings-\(UUID().uuidString)")!)
}
