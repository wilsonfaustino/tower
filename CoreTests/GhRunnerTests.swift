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

// Polls, because a killed process can stay a zombie for a moment before its parent reaps it.
private func processIsGone(_ processIdentifier: pid_t) async -> Bool {
  for _ in 0..<40 {
    if kill(processIdentifier, 0) != 0 { return true }
    try? await Task.sleep(for: .milliseconds(50))
  }
  return false
}

@Test func runnerKillsTheWholeProcessGroupWhenTheInterruptIsIgnored() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: "ignoring-brew-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  // Like a brew that does not stop: it and its child (a git fetch, say) ignore SIGINT and SIGTERM.
  let childScript = "trap '' INT TERM; echo $$ > \"$0/child\"; while :; do /bin/sleep 0.1; done"
  let script = "trap '' INT TERM; echo $$ > \"$0/parent\"; /bin/sh -c \"$1\" \"$0\" & while :; do /bin/sleep 0.1; done"
  await #expect(throws: GhRunner.Failure.timedOut) {
    try await GhRunner.run(
      path: "/bin/sh", arguments: ["-c", script, directory.path, childScript],
      readsStandardError: false, timeout: .seconds(1), interruptsAtTimeLimit: true, interruptGracePeriod: .seconds(1)
    )
  }
  let parentIdentifier = try #require(pid_t(String(contentsOf: directory.appending(path: "parent"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
  let childIdentifier = try #require(pid_t(String(contentsOf: directory.appending(path: "child"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
  defer {
    kill(parentIdentifier, SIGKILL)
    kill(childIdentifier, SIGKILL)
  }
  // A retry starts only after brew and its children are gone, so nothing still holds brew's lock.
  #expect(await processIsGone(parentIdentifier))
  #expect(await processIsGone(childIdentifier))
}
