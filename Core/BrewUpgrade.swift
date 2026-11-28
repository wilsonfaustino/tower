import Foundation

// Updates the app with Homebrew: `brew update --force`, then `brew upgrade --cask`, then a relaunch.
public enum BrewUpgrade {
  public enum Outcome: Equatable, Sendable {
    case succeeded
    case failed
  }

  static let brewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
  public static let caskFullName = "wilsonfaustino/tap/tower-menubar"
  public static let stepTimeout: Duration = .seconds(300)
  public static let listTimeout = GhRunner.defaultTimeout

  // HOMEBREW_NO_ASK: brew 7 asks [y/n] by default, and nobody can answer it here.
  // HOMEBREW_NO_UPGRADE_QUIT_CASKS: brew 7 quits running cask apps by default; the app quits itself after brew exits.
  // HOMEBREW_NO_AUTO_UPDATE: the explicit `update --force` step replaces auto update.
  // HOMEBREW_NO_INSTALL_CLEANUP: a due periodic cleanup would also remove old versions of unrelated formulae.
  // PATH: apps opened from Finder do not get the shell PATH.
  // Variables, not flags: an older brew rejects an unknown flag but ignores an unknown variable.
  static func environment(brewPath: String) -> [String: String] {
    let brewDirectory = URL(fileURLWithPath: brewPath).deletingLastPathComponent().path
    return [
      "HOMEBREW_NO_ASK": "1",
      "HOMEBREW_NO_UPGRADE_QUIT_CASKS": "1",
      "HOMEBREW_NO_AUTO_UPDATE": "1",
      "HOMEBREW_NO_INSTALL_CLEANUP": "1",
      "PATH": "\(brewDirectory):/usr/bin:/bin:/usr/sbin:/sbin",
    ]
  }

  // A Mac can have both the Apple silicon and the Intel Homebrew, and either one can own the cask.
  public static func findBrews(isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> [String] {
    brewPaths.filter(isExecutable)
  }

  // True when this brew installed the cask and the cask's app is the copy at bundleURL. brew upgrades only that
  // copy, so any other copy (a zip install, a build folder) cannot update itself.
  // nil means brew did not finish (time limit or launch failure), so the caller can ask again later.
  public static func caskOwnsBundle(
    brewPath: String,
    caskFullName: String,
    bundleURL: URL,
    timeout: Duration = listTimeout
  ) async -> Bool? {
    guard let output = await run(brewPath: brewPath, arguments: ["list", "--cask", caskFullName], timeout: timeout) else {
      return nil
    }
    guard output.exitStatus == 0 else { return false }
    let bundlePath = bundleURL.resolvingSymlinksInPath().path
    return listedAppURLs(listOutput: String(decoding: output.standardOutput, as: UTF8.self))
      .contains { $0.resolvingSymlinksInPath().path == bundlePath }
  }

  // brew 7 prints one path per line, the app as its Caskroom symlink. An older brew prints "<path> (N files, size)".
  static func listedAppURLs(listOutput: String) -> [URL] {
    listOutput.split(separator: "\n").compactMap { line in
      guard let appRange = line.range(of: ".app", options: .backwards), line.hasPrefix("/") else { return nil }
      let rest = line[appRange.upperBound...]
      guard rest.isEmpty || rest.hasPrefix(" (") else { return nil }
      return URL(fileURLWithPath: String(line[..<appRange.upperBound]))
    }
  }

  // The full path picks the brew that owns the cask on a Mac with both the Apple silicon and the Intel Homebrew.
  public static func upgradeCommand(brewPath: String) -> String {
    "\(brewPath) upgrade --cask \(caskFullName)"
  }

  public static func updateHomebrew(brewPath: String, timeout: Duration = stepTimeout) async -> Outcome {
    await outcome(brewPath: brewPath, arguments: ["update", "--force"], timeout: timeout)
  }

  public static func upgrade(brewPath: String, caskFullName: String, timeout: Duration = stepTimeout) async -> Outcome {
    await outcome(brewPath: brewPath, arguments: ["upgrade", "--cask", caskFullName], timeout: timeout)
  }

  // brew exits 0 when the latest version is already installed, so exit 0 alone does not prove an upgrade.
  // Reads the plist from disk: Bundle caches its Info.plist.
  public static func installedVersionIsNewer(bundleURL: URL, currentVersion: String) -> Bool {
    let plistURL = bundleURL.appending(path: "Contents/Info.plist")
    guard
      let plist = NSDictionary(contentsOf: plistURL),
      let installedVersion = plist["CFBundleShortVersionString"] as? String
    else { return false }
    return ReleaseCheck.compareVersions(currentVersion, installedVersion) == .orderedAscending
  }

  // The path goes in as $2, never into the script text, so spaces and quotes in it are safe.
  // The script gives up without running open when the app is still alive after waitLimitSeconds (a cancelled quit).
  // The loop sleeps 0.2 s per turn, so the limit is 5 turns per second.
  public static func relaunchArguments(processIdentifier: Int32, bundlePath: String, waitLimitSeconds: Int = 60) -> [String] {
    let relaunchScript = """
      waited=0; while kill -0 "$1" 2>/dev/null; do \
      [ "$waited" -ge \(waitLimitSeconds * 5) ] && exit 1; sleep 0.2; waited=$((waited + 1)); done; \
      exec /usr/bin/open "$2"
      """
    return ["-c", relaunchScript, "sh", String(processIdentifier), bundlePath]
  }

  private static func outcome(brewPath: String, arguments: [String], timeout: Duration) async -> Outcome {
    await run(brewPath: brewPath, arguments: arguments, timeout: timeout)?.exitStatus == 0 ? .succeeded : .failed
  }

  // nil when brew did not finish: it could not launch or hit the time limit.
  private static func run(brewPath: String, arguments: [String], timeout: Duration) async -> GhRunner.Output? {
    do throws(GhRunner.Failure) {
      let output = try await GhRunner.run(
        path: brewPath,
        arguments: arguments,
        readsStandardError: false,
        timeout: timeout,
        extraEnvironment: environment(brewPath: brewPath),
        interruptsAtTimeLimit: true
      )
      return output
    } catch {
      return nil
    }
  }
}
