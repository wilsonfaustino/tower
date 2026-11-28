@testable import Core
import Foundation
import Testing

// A stand-in for gh that never ends. exec keeps one process, so terminate closes the pipes.
private func makeHangingGh() throws -> URL {
  let scriptURL = FileManager.default.temporaryDirectory.appending(path: "hanging-gh-\(UUID().uuidString)")
  try Data("#!/bin/sh\nexec /bin/sleep 60\n".utf8).write(to: scriptURL)
  try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
  return scriptURL
}

@Test func runnerReturnsOutputAndExitStatus() async throws {
  let output = try await GhRunner.run(path: "/bin/sh", arguments: ["-c", "echo out; echo err >&2; exit 3"], readsStandardError: true)
  #expect(output.exitStatus == 3)
  #expect(String(decoding: output.standardOutput, as: UTF8.self) == "out\n")
  #expect(String(decoding: output.standardError, as: UTF8.self) == "err\n")
}

@Test func runnerDrainsOutputLargerThanThePipeBuffer() async throws {
  // 200 KB on each pipe is more than the 64 KB pipe buffer.
  let script = "head -c 204800 /dev/zero; head -c 204800 /dev/zero >&2"
  let output = try await GhRunner.run(path: "/bin/sh", arguments: ["-c", script], readsStandardError: true, timeout: .seconds(10))
  #expect(output.standardOutput.count == 204_800)
  #expect(output.standardError.count == 204_800)
}

@Test func runnerStopsAProcessAtTheTimeLimit() async {
  let clock = ContinuousClock()
  let start = clock.now
  await #expect(throws: GhRunner.Failure.timedOut) {
    try await GhRunner.run(path: "/bin/sleep", arguments: ["60"], readsStandardError: true, timeout: .seconds(1))
  }
  #expect(clock.now - start < .seconds(5))
}

@Test func runnerReportsALaunchFailure() async {
  await #expect(throws: GhRunner.Failure.launchFailed) {
    try await GhRunner.run(path: "/nonexistent/gh", arguments: [], readsStandardError: false)
  }
}

@Test func runnerAddsExtraEnvironmentToTheInheritedOne() async throws {
  let inheritedHome = try #require(ProcessInfo.processInfo.environment["HOME"])
  let output = try await GhRunner.run(
    path: "/bin/sh", arguments: ["-c", "echo \"$TOWER_TEST_VALUE:$HOME\""],
    readsStandardError: false, extraEnvironment: ["TOWER_TEST_VALUE": "set"]
  )
  #expect(String(decoding: output.standardOutput, as: UTF8.self) == "set:\(inheritedHome)\n")
}

@Test func runnerExtraEnvironmentOverridesAnInheritedKey() async throws {
  let output = try await GhRunner.run(
    path: "/bin/sh", arguments: ["-c", "echo \"$HOME\""],
    readsStandardError: false, extraEnvironment: ["HOME": "/tower-test-home"]
  )
  #expect(String(decoding: output.standardOutput, as: UTF8.self) == "/tower-test-home\n")
}

@Test func runnerGivesTheProcessAnEmptyStdin() async throws {
  // read fails on EOF at once; with an open stdin it would wait until the time limit.
  let output = try await GhRunner.run(
    path: "/bin/sh", arguments: ["-c", "read answer; echo \"exit $?\""],
    readsStandardError: false, timeout: .seconds(5)
  )
  #expect(String(decoding: output.standardOutput, as: UTF8.self) == "exit 1\n")
}

@Test func runnerSendsInterruptAtTheTimeLimitWhenAsked() async throws {
  let markerURL = FileManager.default.temporaryDirectory.appending(path: "interrupt-marker-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: markerURL) }
  // Like brew update: clean up on SIGINT, then exit. The sleep runs in the background so the trap fires at once.
  // A background job ignores SIGINT in a non-interactive shell, so the trap stops it with SIGTERM.
  let script = "trap 'kill $!; touch \"$0\"; exit 130' INT; /bin/sleep 60 & wait"
  await #expect(throws: GhRunner.Failure.timedOut) {
    try await GhRunner.run(
      path: "/bin/sh", arguments: ["-c", script, markerURL.path],
      readsStandardError: false, timeout: .seconds(1), interruptsAtTimeLimit: true
    )
  }
  #expect(FileManager.default.fileExists(atPath: markerURL.path))
}

@Test func runnerWaitsForTheCleanupAfterTheInterrupt() async throws {
  let markerURL = FileManager.default.temporaryDirectory.appending(path: "cleanup-marker-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: markerURL) }
  let script = "trap 'kill $!; /bin/sleep 1; touch \"$0\"; exit 130' INT; /bin/sleep 60 & wait"
  let clock = ContinuousClock()
  let start = clock.now
  await #expect(throws: GhRunner.Failure.timedOut) {
    try await GhRunner.run(
      path: "/bin/sh", arguments: ["-c", script, markerURL.path],
      readsStandardError: false, timeout: .seconds(1), interruptsAtTimeLimit: true
    )
  }
  #expect(clock.now - start >= .seconds(1.9))
  #expect(clock.now - start < .seconds(5))
  #expect(FileManager.default.fileExists(atPath: markerURL.path))
}

private func processIdentifier(in fileURL: URL) throws -> pid_t {
  try #require(pid_t(String(contentsOf: fileURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
}

// Runs a brew stand-in with a child (a git fetch, say). By default the child ignores SIGINT and SIGTERM.
// Returns both process ids, and whether the child wrote its cleanup marker.
private func runPastTheTimeLimit(
  parentTrap: String, childTrap: String = "trap '' INT TERM"
) async throws -> (parent: pid_t, child: pid_t, childCleanedUp: Bool) {
  let directory = FileManager.default.temporaryDirectory.appending(path: "ignoring-brew-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let childScript = "\(childTrap); echo $$ > \"$0/child\"; while :; do /bin/sleep 0.1; done"
  let script = "\(parentTrap); echo $$ > \"$0/parent\"; /bin/sh -c \"$1\" \"$0\" & while :; do /bin/sleep 0.1; done"
  await #expect(throws: GhRunner.Failure.timedOut) {
    try await GhRunner.run(
      path: "/bin/sh", arguments: ["-c", script, directory.path, childScript],
      readsStandardError: false, timeout: .seconds(1), interruptsAtTimeLimit: true, interruptGracePeriod: .seconds(1)
    )
  }
  return (
    try processIdentifier(in: directory.appending(path: "parent")),
    try processIdentifier(in: directory.appending(path: "child")),
    FileManager.default.fileExists(atPath: directory.appending(path: "cleaned").path)
  )
}

// Checked at once when run returns: a retry starts right then, so nothing may still hold brew's lock.
private func expectGone(_ processIdentifiers: [pid_t]) {
  for processIdentifier in processIdentifiers {
    let isGone = kill(processIdentifier, 0) != 0
    #expect(isGone)
    if !isGone { kill(processIdentifier, SIGKILL) }
  }
}

@Test func runnerKillsTheWholeProcessGroupWhenTheInterruptIsIgnored() async throws {
  let processes = try await runPastTheTimeLimit(parentTrap: "trap '' INT TERM")
  expectGone([processes.parent, processes.child])
}

// Like brew update: it exits on SIGINT, but a child that holds the inherited lock can live on.
@Test func runnerKillsAChildThatOutlivesTheInterruptedProcess() async throws {
  let processes = try await runPastTheTimeLimit(parentTrap: "trap 'exit 130' INT")
  expectGone([processes.parent, processes.child])
}

// Like brew update, whose SIGINT trap stops its children with pkill (SIGTERM) and exits. The child still gets the
// grace period to clean up.
@Test func runnerLetsAChildFinishItsCleanupAfterTheInterruptedProcessExits() async throws {
  let processes = try await runPastTheTimeLimit(
    parentTrap: "trap 'kill $!; exit 130' INT",
    childTrap: "trap '/bin/sleep 0.3; touch \"$0/cleaned\"; exit 143' TERM"
  )
  #expect(processes.childCleanedUp)
  expectGone([processes.parent, processes.child])
}
