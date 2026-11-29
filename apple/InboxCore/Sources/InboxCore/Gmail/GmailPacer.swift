import Foundation

/// a pause ``GmailPacer`` started after a usage limit, as a debug log reports it.
public struct GmailBackoff: Sendable, Hashable {
  /// the HTTP status Google answered with.
  public let status: Int
  /// google's reason, when it gave one.
  public let reason: String?
  /// how many limits in a row this is, 1 for the first.
  public let strike: Int
  /// how long calls now wait, in milliseconds.
  public let pauseMs: Int64
  /// the urgency of the call that hit the limit.
  public let priority: CallPriority
}

/// paces every Gmail call made with one token, as Android's `RateGate` does.
///
/// At most ``GmailPace/maxConcurrent`` calls run at once and the most urgent waiting call goes next
/// (``GmailPace/nextCall(_:state:now:)``, which also yields and spaces saved-copy reads). After
/// Google says to slow down, every call waits out one shared pause
/// (``GmailPace/backoffMs(strike:retryAfterSeconds:jitter:)``), saved-copy reads longer
/// (``GmailPace/savingHeldUntil(_:)``), and a read is tried again up to
/// ``GmailPace/readRetries`` times. ``GmailClient`` sends every call but `drafts.send` through one.
///
/// ```swift
/// let pacer = GmailPacer()
/// let data = try await pacer.perform(priority: .visible, isRead: true) { try await fetch() }
/// ```
public actor GmailPacer {
  private struct Ticket {
    let order: Int64
    let priority: CallPriority
    let continuation: CheckedContinuation<Bool, any Error>
  }

  private let now: @Sendable () -> Int64
  private let sleep: @Sendable (Int64) async throws -> Void
  private let jitter: @Sendable () -> Double
  private let onBackoff: @Sendable (GmailBackoff) -> Void

  private var waiting: [Ticket] = []
  private var asked: Int64 = 0
  private var running = 0
  private var runningSaving = 0
  private var strikes = 0
  private var savingStartedAt: Int64 = 0
  private var savingHeld: Int64 = 0
  private var wakeAt: Int64?
  private var wakeTimer: Task<Void, Never>?

  /// when calls may go again after a usage limit, epoch milliseconds; 0 when they may go now.
  public private(set) var pausedUntil: Int64 = 0

  /// calls waiting for a slot.
  var waitingCount: Int { waiting.count }

  /// calls holding a slot.
  var runningCount: Int { running }

  /// makes a pacer reading the time from `now` (epoch milliseconds), waiting with `sleep`
  /// (milliseconds), and stretching pauses by `jitter` (0 up to 1); `onBackoff` hears of each pause.
  public init(
    now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
    sleep: @escaping @Sendable (Int64) async throws -> Void = {
      try await Task.sleep(for: .milliseconds($0))
    },
    jitter: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
    onBackoff: @escaping @Sendable (GmailBackoff) -> Void = { _ in }
  ) {
    self.now = now
    self.sleep = sleep
    self.jitter = jitter
    self.onBackoff = onBackoff
  }

  /// runs `call` in its turn at `priority`; a usage limit starts a pause, after which a read
  /// (`isRead`) is tried again and a write's error reaches the caller.
  public func perform<Result: Sendable>(
    priority: CallPriority, isRead: Bool, _ call: @Sendable () async throws -> Result
  ) async throws -> Result {
    var attempt = 0
    while true {
      do {
        let result = try await withSlot(priority: priority, call)
        passed()
        return result
      } catch let error as GoogleAPIError
        where GmailPace.isUsageLimit(status: error.status, reason: error.reason)
      {
        slowDown(
          status: error.status, reason: error.reason,
          retryAfterSeconds: error.retryAfterSeconds.map(Double.init), priority: priority)
        guard GmailPace.retriesAfterLimit(isRead: isRead, attempt: attempt) else { throw error }
        attempt += 1
      }
    }
  }

  /// runs `call` once a slot is free for it at `priority`.
  func withSlot<Result: Sendable>(
    priority: CallPriority, _ call: @Sendable () async throws -> Result
  ) async throws -> Result {
    let saving = try await acquire(priority: priority)
    do {
      let result = try await call()
      finish(saving: saving)
      return result
    } catch {
      finish(saving: saving)
      throw error
    }
  }

  /// starts the pause after a usage limit hit by a `priority` call and returns when it ends; a
  /// limit met while a pause already runs counts as the same strike and leaves it as it is.
  @discardableResult
  func slowDown(
    status: Int, reason: String?, retryAfterSeconds: Double?, priority: CallPriority
  ) -> Int64 {
    let at = now()
    if pausedUntil > at {
      return pausedUntil
    } else {
      strikes += 1
      let pause = GmailPace.backoffMs(
        strike: strikes, retryAfterSeconds: retryAfterSeconds, jitter: jitter())
      pausedUntil = at + pause
      savingHeld = GmailPace.savingHeldUntil(pausedUntil)
      onBackoff(
        GmailBackoff(
          status: status, reason: reason, strike: strikes, pauseMs: pause, priority: priority))
      startTurns()
      return pausedUntil
    }
  }

  /// notes a call that went through: the next limit starts the backoff over, and a past pause ends.
  func passed() {
    strikes = 0
    if pausedUntil != 0 && pausedUntil <= now() { pausedUntil = 0 }
  }

  // resolves to whether the call started as a saved-copy read.
  private func acquire(priority: CallPriority) async throws -> Bool {
    try Task.checkCancellation()
    asked += 1
    let order = asked
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        waiting.append(Ticket(order: order, priority: priority, continuation: continuation))
        startTurns()
      }
    } onCancel: {
      Task { await self.cancelWaiting(order: order) }
    }
  }

  // a ticket already granted keeps its slot; its call runs and frees it.
  private func cancelWaiting(order: Int64) {
    guard let index = waiting.firstIndex(where: { $0.order == order }) else { return }
    waiting.remove(at: index).continuation.resume(throwing: CancellationError())
  }

  private func finish(saving: Bool) {
    running -= 1
    if saving { runningSaving -= 1 }
    startTurns()
  }

  private func startTurns() {
    while true {
      let at = now()
      let calls = waiting.map {
        WaitingCall(id: String($0.order), priority: $0.priority, order: $0.order)
      }
      let state = PaceState(
        running: running, runningSaving: runningSaving, pausedUntil: pausedUntil,
        savingStartedAt: savingStartedAt, savingHeldUntil: savingHeld)
      let turn = GmailPace.nextCall(calls, state: state, now: at)
      guard let id = turn.id, let index = waiting.firstIndex(where: { String($0.order) == id })
      else {
        scheduleWake(turn.wakeAt)
        return
      }
      let ticket = waiting.remove(at: index)
      let saving = ticket.priority == .saving
      running += 1
      if saving {
        runningSaving += 1
        savingStartedAt = at
      }
      ticket.continuation.resume(returning: saving)
    }
  }

  // only a clock (a pause, or saved-copy spacing and hold) needs a timer; a call ending looks again.
  // An earlier timer stays, since its wake looks again and sets the next one.
  private func scheduleWake(_ wanted: Int64?) {
    guard let wanted else { return }
    if let wakeAt, wakeAt <= wanted { return }
    wakeTimer?.cancel()
    wakeAt = wanted
    let delay = max(0, wanted - now())
    wakeTimer = Task { [sleep] in
      do {
        try await sleep(delay)
      } catch {
        return
      }
      self.wake(at: wanted)
    }
  }

  private func wake(at wanted: Int64) {
    guard wakeAt == wanted else { return }
    wakeAt = nil
    wakeTimer = nil
    startTurns()
  }
}
