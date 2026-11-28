import AppKit
import Core
import Observation

// Runs the Homebrew update for the Update button and relaunches the app when a newer version is on disk.
@MainActor
@Observable
final class AppUpdater {
  enum State {
    // inconclusive: a brew did not finish, so it may own the cask; the next time the controls appear, they ask again.
    case unknown, preparing, inconclusive, unavailable, ready, checking, updating, failed, noNewVersion
  }

  private(set) var state = State.unknown
  @ObservationIgnored private(set) var brewPath: String?
  @ObservationIgnored private let findBrews: () -> [String]
  @ObservationIgnored private let bundleURL: URL
  @ObservationIgnored private var isAskingBrew = false

  init(findBrews: @escaping () -> [String] = { BrewUpgrade.findBrews() }, bundleURL: URL = Bundle.main.bundleURL) {
    self.findBrews = findBrews
    self.bundleURL = bundleURL
  }

  // Runs once per launch, and again after an inconclusive check. isAskingBrew is set before the first await, so a
  // second control on screen cannot start a second check. A retry keeps Download on screen while brew answers.
  func prepareIfNeeded() async {
    guard state == .unknown || state == .inconclusive, !isAskingBrew else { return }
    isAskingBrew = true
    defer { isAskingBrew = false }
    if state == .unknown { state = .preparing }
    // Demo mode runs only the brew from -demoBrewPath, so the Update button cannot install a real version by accident.
    let candidateBrewPaths = DemoLaunch.isActive ? (DemoLaunch.brewPath.map { [$0] } ?? []) : findBrews()
    var hasUnfinishedCheck = false
    for candidateBrewPath in candidateBrewPaths {
      let caskOwnsBundle = await BrewUpgrade.caskOwnsBundle(
        brewPath: candidateBrewPath, caskFullName: BrewUpgrade.caskFullName, bundleURL: bundleURL)
      switch caskOwnsBundle {
      case true:
        brewPath = candidateBrewPath
        state = .ready
        return
      case false: continue
      case nil: hasUnfinishedCheck = true
      }
    }
    state = hasUnfinishedCheck ? .inconclusive : .unavailable
  }

  // nil until a brew that owns this copy is known, so nobody copies a command that would update another copy.
  var upgradeCommand: String? {
    brewPath.map(BrewUpgrade.upgradeCommand(brewPath:))
  }

  var statusMessage: String? {
    switch state {
    case .failed: "Update failed."
    case .noNewVersion: "No new version yet."
    default: nil
    }
  }

  func update() async {
    guard [.ready, .failed, .noNewVersion].contains(state), let brewPath else { return }
    state = .checking
    guard await BrewUpgrade.updateHomebrew(brewPath: brewPath) == .succeeded else {
      state = .failed
      return
    }
    state = .updating
    guard await BrewUpgrade.upgrade(brewPath: brewPath, caskFullName: BrewUpgrade.caskFullName) == .succeeded else {
      state = .failed
      return
    }
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    // A relaunch would drop the demo arguments and start real data and Keychain access, so demo mode never relaunches.
    guard !DemoLaunch.isActive, BrewUpgrade.installedVersionIsNewer(bundleURL: bundleURL, currentVersion: currentVersion) else {
      state = .noNewVersion
      return
    }
    let relauncher = Process()
    relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
    relauncher.arguments = BrewUpgrade.relaunchArguments(
      processIdentifier: ProcessInfo.processInfo.processIdentifier,
      bundlePath: Bundle.main.bundlePath
    )
    do {
      try relauncher.run()
    } catch {
      state = .failed
      return
    }
    NSApplication.shared.terminate(nil)
  }
}
