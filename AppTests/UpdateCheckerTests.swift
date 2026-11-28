import Core
import Foundation
import Testing

@testable import Tower

private struct FetchFailure: Error {}

// Tests that build a controller get a checker that never reaches GitHub.
@MainActor func makeOfflineUpdateChecker(
  fetchNewerVersion: @escaping @Sendable (String) async throws -> String? = { _ in throw URLError(.notConnectedToInternet) }
) -> UpdateChecker {
  // No brew path, so an update notice on screen never runs the host's brew.
  let checker = UpdateChecker(
    currentVersion: "0.4.0", fetchNewerVersion: fetchNewerVersion, appUpdater: AppUpdater(findBrews: { [] }))
  checker.demoScenario = nil
  return checker
}

// Bounded, so a regression fails an expectation instead of hanging the test run.
@MainActor func yieldUntilTrue(maxYields: Int = 1000, _ condition: () -> Bool) async {
  for _ in 0..<maxYields where !condition() { await Task.yield() }
}

@MainActor struct UpdateCheckerTests {
  private func makeChecker(
    currentVersion: String? = "0.4.0", fetchNewerVersion: @escaping @Sendable (String) async throws -> String?
  ) -> UpdateChecker {
    let checker = UpdateChecker(currentVersion: currentVersion, fetchNewerVersion: fetchNewerVersion)
    checker.demoScenario = nil
    return checker
  }

  @Test func newerReleaseSetsTheAvailableVersion() async {
    let checker = makeChecker { _ in "0.5.0" }
    #expect(await checker.checkNow() == .newer("0.5.0"))
    #expect(checker.availableVersion == "0.5.0")
  }

  @Test func checkSendsTheRunningVersion() async {
    let checker = makeChecker { currentVersion in currentVersion == "0.4.0" ? "0.5.0" : nil }
    #expect(await checker.checkNow() == .newer("0.5.0"))
  }

  @Test func currentReleaseClearsTheAvailableVersion() async {
    let isReleased = LockedFlag()
    let checker = makeChecker { _ in isReleased.value ? nil : "0.5.0" }
    _ = await checker.checkNow()
    isReleased.value = true
    #expect(await checker.checkNow() == .upToDate("0.4.0"))
    #expect(checker.availableVersion == nil)
  }

  @Test func failedCheckKeepsTheLastResult() async {
    let shouldFail = LockedFlag()
    let checker = makeChecker { _ in
      if shouldFail.value { throw FetchFailure() }
      return "0.5.0"
    }
    _ = await checker.checkNow()
    shouldFail.value = true
    // The known newer version still stands, so Check for Updates opens the panel instead of an error alert.
    #expect(await checker.checkNow() == .newer("0.5.0"))
    #expect(checker.availableVersion == "0.5.0")
  }

  @Test func failedCheckWithNoKnownVersionFails() async {
    let checker = makeChecker { _ in throw FetchFailure() }
    #expect(await checker.checkNow() == .failed)
    #expect(checker.availableVersion == nil)
  }

  @Test func missingBundleVersionFailsWithoutAFetch() async {
    let fetchCount = LockedCounter()
    let checker = makeChecker(currentVersion: nil) { _ in
      fetchCount.increment()
      return "0.5.0"
    }
    #expect(await checker.checkNow() == .failed)
    #expect(fetchCount.value == 0)
  }

  @Test func demoModeMakesNoNetworkCall() async {
    let fetchCount = LockedCounter()
    let checker = makeChecker { _ in
      fetchCount.increment()
      return "0.5.0"
    }
    checker.demoScenario = DemoScenario(name: .typical, now: .now)
    #expect(await checker.checkNow() == .upToDate("0.4.0"))
    checker.demoScenario = DemoScenario(name: .offline, now: .now)
    #expect(await checker.checkNow() == .failed)
    // The update scenario's check fails, and the version that start() found still stands.
    checker.demoScenario = DemoScenario(name: .update, now: .now)
    checker.start()
    #expect(checker.availableVersion == "1.0.0")
    #expect(await checker.checkNow() == .newer("1.0.0"))
    #expect(fetchCount.value == 0)
  }

  @Test func startChecksAtOnceAndOnlyOnce() async {
    let fetchCount = LockedCounter()
    let checker = makeChecker { _ in
      fetchCount.increment()
      return "0.5.0"
    }
    checker.start()
    checker.start()
    await yieldUntilTrue { checker.availableVersion != nil }
    #expect(checker.availableVersion == "0.5.0")
    #expect(fetchCount.value == 1)
  }

  @Test func overlappingChecksShareOneFetch() async {
    let fetchCount = LockedCounter()
    let (releaseGate, openGate) = AsyncStream<Void>.makeStream()
    // Only the first fetch waits at the gate. A second fetch (a coalescing regression) returns at once,
    // because two readers of one AsyncStream crash the test process.
    let checker = makeChecker { _ in
      if fetchCount.incrementAndGet() == 1 {
        for await _ in releaseGate {}
      }
      return "0.5.0"
    }
    let firstCheck = Task { await checker.checkNow() }
    await yieldUntilTrue { fetchCount.value == 1 }
    #expect(fetchCount.value == 1)
    // checkNow joins the pending check before its first suspension, in the same main actor turn that sets the flag.
    let secondStarted = LockedFlag()
    let secondCheck = Task {
      secondStarted.value = true
      return await checker.checkNow()
    }
    await yieldUntilTrue { secondStarted.value }
    #expect(secondStarted.value)
    openGate.finish()
    #expect(await [firstCheck.value, secondCheck.value] == [.newer("0.5.0"), .newer("0.5.0")])
    #expect(fetchCount.value == 1)
    _ = await checker.checkNow()
    #expect(fetchCount.value == 2)
  }

  // Check for Updates can join the daily check. When that check fails, the joining caller also keeps the known version.
  @Test func joiningAFailingCheckKeepsTheKnownVersion() async {
    let fetchCount = LockedCounter()
    let (releaseGate, openGate) = AsyncStream<Void>.makeStream()
    let checker = makeChecker { _ in
      switch fetchCount.incrementAndGet() {
      case 1: return "0.5.0"
      case 2:
        for await _ in releaseGate {}
        throw FetchFailure()
      default: throw FetchFailure()
      }
    }
    _ = await checker.checkNow()
    let firstCheck = Task { await checker.checkNow() }
    await yieldUntilTrue { fetchCount.value == 2 }
    let secondStarted = LockedFlag()
    let secondCheck = Task {
      secondStarted.value = true
      return await checker.checkNow()
    }
    await yieldUntilTrue { secondStarted.value }
    openGate.finish()
    #expect(await [firstCheck.value, secondCheck.value] == [.newer("0.5.0"), .newer("0.5.0")])
    #expect(fetchCount.value == 2)
  }
}

final class LockedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var storedValue = false
  var value: Bool {
    get { lock.withLock { storedValue } }
    set { lock.withLock { storedValue = newValue } }
  }
}

final class LockedCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var value: Int { lock.withLock { count } }
  func increment() { lock.withLock { count += 1 } }
  func incrementAndGet() -> Int {
    lock.withLock {
      count += 1
      return count
    }
  }
}
