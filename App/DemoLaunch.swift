#if DEBUG
import Core
import Foundation
import os

// Debug-only launch argument: `-demo <scenario>` shows fixed fake data and makes no network calls.
enum DemoLaunch {
  static let scenario: DemoScenario? = {
    guard let launchValue = DemoScenario.launchValue(arguments: ProcessInfo.processInfo.arguments) else { return nil }
    if DemoScenario.Name(rawValue: launchValue) == nil {
      let validNames = DemoScenario.Name.allCases.map(\.rawValue).joined(separator: ", ")
      Logger(subsystem: "dev.wilsonfaustino.Tower", category: "demo").error(
        "Unknown demo scenario \"\(launchValue, privacy: .public)\". Valid names: \(validNames, privacy: .public). Using typical."
      )
    }
    return DemoScenario(name: DemoScenario.Name(launchValue: launchValue), now: .now)
  }()

  // Settings tests and Reconnect use real credentials, so demo mode turns them off.
  static let isActive = scenario != nil
  // Only the notify scenario posts real notifications, so it can test the banner and its click.
  static let postsNotifications = scenario?.name == .notify
  // `-demoBrewPath <path>`: the brew that a demo run uses for the Update button. Without it, demo mode runs no brew.
  static let brewPath = isActive ? UserDefaults.standard.string(forKey: "demoBrewPath") : nil
  // Settings that a demo run changes go to this store, so they never reach the real settings. Each demo run starts
  // it empty. Launch arguments such as `-panelLayout` still apply, because every store reads the argument domain.
  // UserDefaults is thread-safe, so any actor can read this store.
  nonisolated(unsafe) static let settingsDefaults =
    isActive ? emptyDefaults(suiteName: "dev.wilsonfaustino.Tower.demo") : .standard

  static func emptyDefaults(suiteName: String) -> UserDefaults {
    UserDefaults.standard.removePersistentDomain(forName: suiteName)
    return UserDefaults(suiteName: suiteName)!
  }
}
#else
import Foundation

enum DemoLaunch {
  static let isActive = false
  static let postsNotifications = false
  static let brewPath: String? = nil
  nonisolated(unsafe) static let settingsDefaults = UserDefaults.standard
}
#endif
