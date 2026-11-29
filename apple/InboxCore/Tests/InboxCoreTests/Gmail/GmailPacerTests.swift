import Foundation
import Testing

@testable import InboxCore

/// a clock that moves only when the pacer sleeps on it, starting well past the epoch so a first
/// saved-copy read isn't spaced from time 0.
final class PaceClock: @unchecked Sendable {
  static let start: Int64 = 1_700_000_000_000
  private let lock = NSLock()
  private var current = start

  var now: Int64 { lock.withLock { current } }

  var elapsed: Int64 { now - Self.start }

  func advance(_ milliseconds: Int64) {
    lock.withLock { current += max(0, milliseconds) }
  }
}

/// calls that record when they start and hold their slot until released.
actor HeldCalls {
  private(set) var started: [String] = []
  private var released: Set<String> = []
  private var holding: [String: CheckedContinuation<Void, Never>] = [:]

  func start(_ name: String) {
    started.append(name)
  }

  func hold(_ name: String) async {
    if released.contains(name) { return }
    await withCheckedContinuation { holding[name] = $0 }
  }

  func release(_ name: String) {
    released.insert(name)
    holding.removeValue(forKey: name)?.resume()
  }
}

/// things the pacer reported, in order.
actor Reports<Item: Sendable> {
  private(set) var items: [Item] = []

  func add(_ item: Item) {
    items.append(item)
  }
}

private func pacer(
  clock: PaceClock, backoffs: Reports<GmailBackoff> = Reports()
) -> GmailPacer {
  GmailPacer(
    now: { clock.now }, sleep: { clock.advance($0) }, jitter: { 0 },
    onBackoff: { backoff in Task { await backoffs.add(backoff) } })
}

private func eventually(_ condition: @Sendable () async -> Bool) async throws {
  for _ in 0..<2_000 {
    if await condition() { return }
    try await Task.sleep(for: .milliseconds(1))
  }
  Issue.record("condition never held")
}

private func usageLimit(retryAfter: Int? = nil) -> GoogleAPIError {
  GoogleAPIError(
    status: 429, message: "Slow down", reason: "rateLimitExceeded", retryAfterSeconds: retryAfter)
}

private func heldCall(
  _ name: String, priority: CallPriority, pacer: GmailPacer, calls: HeldCalls
) -> Task<Void, any Error> {
  Task {
    try await pacer.withSlot(priority: priority) {
      await calls.start(name)
      await calls.hold(name)
    }
  }
}

@Test func theMostUrgentWaitingCallGoesNext() async throws {
  let gate = pacer(clock: PaceClock())
  let calls = HeldCalls()
  var tasks: [Task<Void, any Error>] = []
  for index in 0..<GmailPace.maxConcurrent {
    tasks.append(heldCall("fill\(index)", priority: .visible, pacer: gate, calls: calls))
  }
  try await eventually { await gate.runningCount == GmailPace.maxConcurrent }
  let asked: [(String, CallPriority)] = [
    ("saving", .saving), ("background", .background), ("visible", .visible), ("action", .action),
  ]
  for (count, (name, priority)) in asked.enumerated() {
    tasks.append(heldCall(name, priority: priority, pacer: gate, calls: calls))
    try await eventually { await gate.waitingCount == count + 1 }
  }
  for index in 0..<GmailPace.maxConcurrent {
    let startedBefore = await calls.started.count
    await calls.release("fill\(index)")
    if index < 3 {
      try await eventually { await calls.started.count == startedBefore + 1 }
    }
  }
  // the saved-copy read yields to the other calls while they run.
  try await eventually { await gate.runningCount == 3 }
  #expect(await gate.waitingCount == 1)
  for name in ["action", "visible", "background"] { await calls.release(name) }
  try await eventually { await calls.started.count == 8 }
  await calls.release("saving")
  for task in tasks { try await task.value }
  #expect(Array(await calls.started.suffix(4)) == ["action", "visible", "background", "saving"])
}

@Test func atMostMaxConcurrentCallsRun() async throws {
  let gate = pacer(clock: PaceClock())
  let calls = HeldCalls()
  var tasks: [Task<Void, any Error>] = []
  for index in 0..<10 {
    tasks.append(heldCall("call\(index)", priority: .visible, pacer: gate, calls: calls))
    try await eventually { await gate.runningCount + gate.waitingCount == index + 1 }
  }
  #expect(await gate.runningCount == GmailPace.maxConcurrent)
  #expect(await calls.started == (0..<GmailPace.maxConcurrent).map { "call\($0)" })
  for index in 0..<10 {
    await calls.release("call\(index)")
    let next = min(10, GmailPace.maxConcurrent + index + 1)
    try await eventually { await calls.started.count == next }
  }
  for task in tasks { try await task.value }
  #expect(await calls.started == (0..<10).map { "call\($0)" })
  #expect(await gate.runningCount == 0)
}

@Test func savedCopyReadsAreSpaced() async throws {
  let clock = PaceClock()
  let gate = pacer(clock: clock)
  let starts = Reports<Int64>()
  try await withThrowingTaskGroup { group in
    for _ in 0..<3 {
      group.addTask { try await gate.withSlot(priority: .saving) { await starts.add(clock.now) } }
    }
    try await group.waitForAll()
  }
  #expect(await starts.items.count == 3)
  // the clock moves only while the pacer waits, so it shows the two spacings waited out.
  #expect(clock.elapsed == 2 * GmailPace.savingSpacingMs)
}

@Test func aUsageLimitPausesThenTheReadIsTriedAgain() async throws {
  let clock = PaceClock()
  let backoffs = Reports<GmailBackoff>()
  let gate = pacer(clock: clock, backoffs: backoffs)
  let attempts = Counter()
  let answer = try await gate.perform(priority: .visible, isRead: true) {
    if await attempts.next() == 1 { throw usageLimit() }
    return "ok"
  }
  #expect(answer == "ok")
  #expect(await attempts.next() == 3)
  #expect(clock.elapsed == GmailPace.firstBackoffMs)
  #expect(await gate.pausedUntil == 0)
  try await eventually { await backoffs.items.count == 1 }
  let backoff = try #require(await backoffs.items.first)
  #expect(backoff.strike == 1 && backoff.pauseMs == GmailPace.firstBackoffMs)
  #expect(backoff.status == 429 && backoff.priority == .visible)
}

@Test func retryAfterSetsThePause() async throws {
  let clock = PaceClock()
  let gate = pacer(clock: clock)
  let attempts = Counter()
  _ = try await gate.perform(priority: .action, isRead: true) {
    if await attempts.next() == 1 { throw usageLimit(retryAfter: 5) }
  }
  #expect(clock.elapsed == 5_000)
}

@Test func aSavedCopyReadIsHeldAfterThePause() async throws {
  let clock = PaceClock()
  let gate = pacer(clock: clock)
  await gate.slowDown(status: 429, reason: nil, retryAfterSeconds: nil, priority: .visible)
  try await gate.withSlot(priority: .saving) {}
  #expect(clock.elapsed == GmailPace.savingHeldUntil(GmailPace.firstBackoffMs))
}

@Test func aWriteIsNotTriedAgainAfterAUsageLimit() async throws {
  let gate = pacer(clock: PaceClock())
  let attempts = Counter()
  await #expect(throws: GoogleAPIError.self) {
    try await gate.perform(priority: .action, isRead: false) {
      _ = await attempts.next()
      throw usageLimit()
    }
  }
  #expect(await attempts.next() == 2)
}

@Test func aReadGivesUpAfterItsRetries() async throws {
  let clock = PaceClock()
  let gate = pacer(clock: clock)
  let attempts = Counter()
  await #expect(throws: GoogleAPIError.self) {
    try await gate.perform(priority: .visible, isRead: true) {
      _ = await attempts.next()
      throw usageLimit()
    }
  }
  #expect(await attempts.next() == GmailPace.readRetries + 2)
  // each limit in a row doubles the pause, waited out before each retry: 1 + 2 + 4 + 8 seconds.
  #expect(clock.elapsed == 15_000)
}

@Test func aCanceledWaitingCallLeavesTheQueue() async throws {
  let gate = pacer(clock: PaceClock())
  let calls = HeldCalls()
  var tasks: [Task<Void, any Error>] = []
  for index in 0..<GmailPace.maxConcurrent {
    tasks.append(heldCall("fill\(index)", priority: .visible, pacer: gate, calls: calls))
  }
  try await eventually { await gate.runningCount == GmailPace.maxConcurrent }
  let waiter = heldCall("waiter", priority: .visible, pacer: gate, calls: calls)
  try await eventually { await gate.waitingCount == 1 }
  waiter.cancel()
  await #expect(throws: CancellationError.self) { try await waiter.value }
  #expect(await gate.waitingCount == 0)
  for index in 0..<GmailPace.maxConcurrent { await calls.release("fill\(index)") }
  for task in tasks { try await task.value }
  #expect(await !calls.started.contains("waiter"))
}
