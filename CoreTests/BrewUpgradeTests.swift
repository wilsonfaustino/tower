@testable import Core
import Foundation
import Testing

private let caskFullName = "wilsonfaustino/tap/tower-menubar"

// A stand-in for brew in its own folder. It logs its arguments and the Homebrew variables, prints a line and exits.
private struct FakeBrew {
  let directory: URL
  let logURL: URL
  var path: String { directory.appending(path: "brew").path }

  init(exitStatus: Int32, body: String? = nil) throws {
    directory = FileManager.default.temporaryDirectory.appending(path: "fake-brew-\(UUID().uuidString)")
    logURL = directory.appending(path: "log")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let logLine = #"echo "$*|$HOMEBREW_NO_ASK|$HOMEBREW_NO_UPGRADE_QUIT_CASKS|$HOMEBREW_NO_AUTO_UPDATE|$HOMEBREW_NO_INSTALL_CLEANUP|$PATH" >> "\#(logURL.path)""#
    let script = body ?? "\(logLine)\nexit \(exitStatus)\n"
    try Data("#!/bin/sh\n\(script)".utf8).write(to: URL(fileURLWithPath: path))
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
  }

  func log() throws -> String { try String(contentsOf: logURL, encoding: .utf8) }
  func remove() { try? FileManager.default.removeItem(at: directory) }
}

private func makeAppBundle(version: String?) throws -> URL {
  let bundleURL = FileManager.default.temporaryDirectory.appending(path: "Tower-\(UUID().uuidString).app")
  let contentsURL = bundleURL.appending(path: "Contents")
  try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
  if let version {
    let plist: NSDictionary = ["CFBundleShortVersionString": version]
    try plist.write(to: contentsURL.appending(path: "Info.plist"))
  }
  return bundleURL
}

@Test func findBrewsListsAppleSiliconPathFirst() {
  #expect(BrewUpgrade.findBrews { _ in true } == ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"])
  #expect(BrewUpgrade.findBrews { $0 == "/usr/local/bin/brew" } == ["/usr/local/bin/brew"])
  #expect(BrewUpgrade.findBrews { _ in false }.isEmpty)
}

@Test func upgradeSendsCaskArgumentsAndNoPromptEnvironment() async throws {
  let fakeBrew = try FakeBrew(exitStatus: 0)
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.upgrade(brewPath: fakeBrew.path, caskFullName: caskFullName) == .succeeded)
  #expect(try fakeBrew.log() == "upgrade --cask \(caskFullName)|1|1|1|1|\(fakeBrew.directory.path):/usr/bin:/bin:/usr/sbin:/sbin\n")
}

@Test func updateHomebrewRunsUpdateForce() async throws {
  let fakeBrew = try FakeBrew(exitStatus: 0)
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.updateHomebrew(brewPath: fakeBrew.path) == .succeeded)
  #expect(try fakeBrew.log().hasPrefix("update --force|1|1|1|1|"))
}

@Test func upgradeIsFailedOnNonZeroExit() async throws {
  let fakeBrew = try FakeBrew(exitStatus: 1)
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.upgrade(brewPath: fakeBrew.path, caskFullName: caskFullName) == .failed)
}

@Test func upgradeIsFailedAtTheTimeLimit() async throws {
  let fakeBrew = try FakeBrew(exitStatus: 0, body: "trap 'kill $!; exit 130' INT\n/bin/sleep 60 &\nwait\n")
  defer { fakeBrew.remove() }
  let clock = ContinuousClock()
  let start = clock.now
  #expect(await BrewUpgrade.upgrade(brewPath: fakeBrew.path, caskFullName: caskFullName, timeout: .seconds(1)) == .failed)
  #expect(clock.now - start < .seconds(5))
}

@Test func upgradeIsFailedWhenBrewCannotLaunch() async {
  #expect(await BrewUpgrade.upgrade(brewPath: "/nonexistent/brew", caskFullName: caskFullName) == .failed)
}

// Piped, brew lists the Caskroom copy, a symlink to the app in appdir. In a terminal it adds "(N files, size)".
private func makeListingBrew(listedAppPaths: [String], exitStatus: Int32 = 0) throws -> FakeBrew {
  let listing = listedAppPaths.map { "echo '\($0)'" }.joined(separator: "\n")
  return try FakeBrew(exitStatus: exitStatus, body: "\(listing)\nexit \(exitStatus)\n")
}

@Test func caskOwnsTheBundleThatItsListedAppPointsTo() async throws {
  let bundleURL = try makeAppBundle(version: "0.8.0")
  let caskroomURL = FileManager.default.temporaryDirectory.appending(path: "Caskroom-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: caskroomURL, withIntermediateDirectories: true)
  let symlinkURL = caskroomURL.appending(path: "Tower.app")
  try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: bundleURL)
  defer {
    try? FileManager.default.removeItem(at: bundleURL)
    try? FileManager.default.removeItem(at: caskroomURL)
  }
  let fakeBrew = try makeListingBrew(listedAppPaths: ["/opt/homebrew/Caskroom/tower-menubar/.metadata/config.json", symlinkURL.path])
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.caskOwnsBundle(brewPath: fakeBrew.path, caskFullName: caskFullName, bundleURL: bundleURL) == true)
}

@Test func caskOwnsTheBundleInTheTerminalListFormat() async throws {
  let bundleURL = try makeAppBundle(version: "0.8.0")
  defer { try? FileManager.default.removeItem(at: bundleURL) }
  let fakeBrew = try makeListingBrew(listedAppPaths: ["==> App", "\(bundleURL.path) (128 files, 5.1MB)"])
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.caskOwnsBundle(brewPath: fakeBrew.path, caskFullName: caskFullName, bundleURL: bundleURL) == true)
}

// A copy outside the cask's install path: brew upgrades the other copy, so this one cannot update itself.
@Test func caskDoesNotOwnAnotherCopyOfTheApp() async throws {
  let bundleURL = try makeAppBundle(version: "0.8.0")
  defer { try? FileManager.default.removeItem(at: bundleURL) }
  let fakeBrew = try makeListingBrew(listedAppPaths: ["/Applications/Tower.app"])
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.caskOwnsBundle(brewPath: fakeBrew.path, caskFullName: caskFullName, bundleURL: bundleURL) == false)
}

@Test func caskOwnsBundleSendsTheListArguments() async throws {
  let fakeBrew = try FakeBrew(exitStatus: 0)
  defer { fakeBrew.remove() }
  _ = await BrewUpgrade.caskOwnsBundle(brewPath: fakeBrew.path, caskFullName: caskFullName, bundleURL: URL(fileURLWithPath: "/Applications/Tower.app"))
  #expect(try fakeBrew.log().hasPrefix("list --cask \(caskFullName)|"))
}

@Test func caskOwnsBundleIsFalseWhenBrewListFails() async throws {
  let bundleURL = try makeAppBundle(version: "0.8.0")
  defer { try? FileManager.default.removeItem(at: bundleURL) }
  let fakeBrew = try makeListingBrew(listedAppPaths: [bundleURL.path], exitStatus: 1)
  defer { fakeBrew.remove() }
  #expect(await BrewUpgrade.caskOwnsBundle(brewPath: fakeBrew.path, caskFullName: caskFullName, bundleURL: bundleURL) == false)
}

@Test func caskOwnsBundleIsUnknownWhenBrewListHangs() async throws {
  let fakeBrew = try FakeBrew(exitStatus: 0, body: "trap 'kill $!; exit 130' INT\n/bin/sleep 60 &\nwait\n")
  defer { fakeBrew.remove() }
  let clock = ContinuousClock()
  let start = clock.now
  let ownsBundle = await BrewUpgrade.caskOwnsBundle(
    brewPath: fakeBrew.path, caskFullName: caskFullName, bundleURL: URL(fileURLWithPath: "/Applications/Tower.app"), timeout: .seconds(1))
  #expect(ownsBundle == nil)
  #expect(clock.now - start < .seconds(5))
}

@Test func caskOwnsBundleIsUnknownWhenBrewCannotLaunch() async {
  let ownsBundle = await BrewUpgrade.caskOwnsBundle(
    brewPath: "/nonexistent/brew", caskFullName: caskFullName, bundleURL: URL(fileURLWithPath: "/Applications/Tower.app"))
  #expect(ownsBundle == nil)
}

@Test func upgradeCommandNamesTheBrewThatOwnsTheCask() {
  #expect(BrewUpgrade.upgradeCommand(brewPath: "/usr/local/bin/brew") == "/usr/local/bin/brew upgrade --cask \(caskFullName)")
}

@Test func installedVersionIsNewerReadsThePlistOnDisk() throws {
  let newerBundle = try makeAppBundle(version: "1.3.0")
  let sameBundle = try makeAppBundle(version: "1.2.1")
  let olderBundle = try makeAppBundle(version: "1.0.0")
  defer { [newerBundle, sameBundle, olderBundle].forEach { try? FileManager.default.removeItem(at: $0) } }
  #expect(BrewUpgrade.installedVersionIsNewer(bundleURL: newerBundle, currentVersion: "1.2.1"))
  #expect(!BrewUpgrade.installedVersionIsNewer(bundleURL: sameBundle, currentVersion: "1.2.1"))
  #expect(!BrewUpgrade.installedVersionIsNewer(bundleURL: olderBundle, currentVersion: "1.2.1"))
}

@Test func installedVersionIsNewerIsFalseWithoutAPlist() throws {
  let emptyBundle = try makeAppBundle(version: nil)
  defer { try? FileManager.default.removeItem(at: emptyBundle) }
  #expect(!BrewUpgrade.installedVersionIsNewer(bundleURL: emptyBundle, currentVersion: "1.2.1"))
}

@Test func relaunchArgumentsPassPathAsArgument() {
  let arguments = BrewUpgrade.relaunchArguments(processIdentifier: 42, bundlePath: "/Applications/Tower Rehearsal.app")
  #expect(arguments.count == 5)
  #expect(arguments[0] == "-c")
  #expect(!arguments[1].contains("Rehearsal"))
  #expect(Array(arguments[2...]) == ["sh", "42", "/Applications/Tower Rehearsal.app"])
}

@Test func relaunchScriptWaitsForTheProcessToExit() async throws {
  let clock = ContinuousClock()
  // Start before run(), so a scheduling delay cannot shorten the measured wait.
  let start = clock.now
  let sleeper = Process()
  sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
  sleeper.arguments = ["1"]
  try sleeper.run()
  // open fails on a path that does not exist, so the script ends right after the wait loop.
  let output = try await GhRunner.run(
    path: "/bin/sh",
    arguments: BrewUpgrade.relaunchArguments(processIdentifier: sleeper.processIdentifier, bundlePath: "/nonexistent/Tower.app"),
    readsStandardError: false,
    timeout: .seconds(5)
  )
  #expect(clock.now - start >= .seconds(1))
  #expect(output.exitStatus != 0)
}

@Test func relaunchScriptGivesUpWhenTheProcessDoesNotExit() async throws {
  let sleeper = Process()
  sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
  sleeper.arguments = ["30"]
  try sleeper.run()
  defer { sleeper.terminate() }
  let clock = ContinuousClock()
  let start = clock.now
  let output = try await GhRunner.run(
    path: "/bin/sh",
    arguments: BrewUpgrade.relaunchArguments(processIdentifier: sleeper.processIdentifier, bundlePath: "/nonexistent/Tower.app", waitLimitSeconds: 1),
    readsStandardError: false,
    timeout: .seconds(10)
  )
  #expect(output.exitStatus != 0)
  #expect(clock.now - start >= .seconds(1))
  #expect(clock.now - start < .seconds(5))
}
