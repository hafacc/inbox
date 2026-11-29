import Foundation

/// how urgent a Gmail call is: a user's action, what is on screen, a background prefetch or
/// refetch, or a read that fills the saved copy (which yields to every other call and is paced).
public enum CallPriority: String, Sendable, Hashable, Codable, CaseIterable {
  /// a user's action.
  case action
  /// what is on screen.
  case visible
  /// a background prefetch or refetch.
  case background
  /// a read that fills the saved copy.
  case saving

  var rank: Int {
    switch self {
    case .action: 0
    case .visible: 1
    case .background: 2
    case .saving: 3
    }
  }
}

/// a Gmail call waiting for its turn.
public struct WaitingCall: Sendable, Hashable, Codable {
  /// the caller's handle for it.
  public let id: String
  /// how urgent it is.
  public let priority: CallPriority
  /// when it asked, as a running count; earlier goes first among equals.
  public let order: Int64

  /// make a waiting call.
  public init(id: String, priority: CallPriority, order: Int64) {
    self.id = id
    self.priority = priority
    self.order = order
  }
}

/// what the device's Gmail calls are doing now, as the choice of the next one needs it.
public struct PaceState: Sendable, Hashable, Codable {
  /// calls running.
  public let running: Int
  /// of those, saved-copy reads (started as `saving`).
  public let runningSaving: Int
  /// when calls may go again after a usage limit, epoch ms; 0 or past when they may go now.
  public let pausedUntil: Int64
  /// when the last saved-copy read started, epoch ms; 0 for never.
  public let savingStartedAt: Int64
  /// when saved-copy reads may go again after a usage limit, epoch ms; 0 or past when they may.
  public let savingHeldUntil: Int64

  /// make a state.
  public init(
    running: Int, runningSaving: Int, pausedUntil: Int64, savingStartedAt: Int64,
    savingHeldUntil: Int64
  ) {
    self.running = running
    self.runningSaving = runningSaving
    self.pausedUntil = pausedUntil
    self.savingStartedAt = savingStartedAt
    self.savingHeldUntil = savingHeldUntil
  }
}

/// the next turn: the waiting call to start now, if any, and else when to look again, if a clock
/// (not a call ending) frees one.
public struct PaceTurn: Sendable, Hashable, Codable {
  /// the id of the call to start now, or nil.
  public let id: String?
  /// when a waiting call may start though none can now, epoch ms, or nil.
  public let wakeAt: Int64?

  /// make a turn.
  public init(id: String?, wakeAt: Int64?) {
    self.id = id
    self.wakeAt = wakeAt
  }
}

/// something that tells the app whether Gmail can be reached.
public enum ConnectionEvent: Sendable, Hashable, Codable {
  /// a Gmail call came back with an HTTP status, error or not.
  case answered(status: Int)
  /// a Gmail call got no answer: no network, the host couldn't be found or connected to.
  case unanswered
  /// a Gmail call was given up after its time limit, which a slow link does too.
  case timedOut
  /// the device gained a network.
  case networkUp
  /// the device has no network left.
  case networkDown

  private enum CodingKeys: String, CodingKey {
    case kind, status
  }

  /// decode an event from its `kind`-tagged JSON.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "answered": self = .answered(status: try container.decode(Int.self, forKey: .status))
    case "unanswered": self = .unanswered
    case "timedOut": self = .timedOut
    case "networkUp": self = .networkUp
    case "networkDown": self = .networkDown
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: container, debugDescription: "Unknown connection event \(kind)")
    }
  }

  /// encode an event as `kind`-tagged JSON.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .answered(let status):
      try container.encode("answered", forKey: .kind)
      try container.encode(status, forKey: .status)
    case .unanswered: try container.encode("unanswered", forKey: .kind)
    case .timedOut: try container.encode("timedOut", forKey: .kind)
    case .networkUp: try container.encode("networkUp", forKey: .kind)
    case .networkDown: try container.encode("networkDown", forKey: .kind)
    }
  }
}

/// how a device paces its Gmail calls (`shared/src/gmail-pace.ts`): how many run at once, which
/// waiting call goes next, how long to back off after Google says to slow down, and when the
/// device shows itself offline.
public enum GmailPace {
  /// most Gmail calls one device runs at once.
  public static let maxConcurrent = 4
  /// the pause after the first usage limit in a row, before jitter.
  public static let firstBackoffMs: Int64 = 1_000
  /// the longest pause, before jitter, however many limits in a row.
  public static let maxBackoffMs: Int64 = 32_000
  /// the longest `Retry-After` heeded, in seconds: a longer one would hold every call, sends too.
  public static let maxRetryAfterSeconds: Double = 60
  /// times a read is tried again after a usage limit before its error reaches the caller.
  public static let readRetries = 4
  /// most saved-copy reads one device runs at once.
  public static let maxSaving = 2
  /// the least time between the starts of two saved-copy reads: at most 4 a second, about 40 of
  /// Gmail's 250 quota units a second for each user, so the rest stay free for what the user asks.
  public static let savingSpacingMs: Int64 = 250
  /// how long saved-copy reads stay held after a usage limit's pause ends, so what the user asks
  /// goes alone while Gmail's quota refills.
  public static let savingHoldMs: Int64 = 30_000

  private static let limitReasons: Set<String> = [
    "rateLimitExceeded", "userRateLimitExceeded", "RATE_LIMIT_EXCEEDED",
  ]

  /// whether a Google API error status and reason are a usage limit, which passes if tried later.
  public static func isUsageLimit(status: Int, reason: String?) -> Bool {
    status == 429 || (status == 403 && reason.map(limitReasons.contains) == true)
  }

  /// the pause after the `strike`-th usage limit in a row (1 for the first), in ms.
  ///
  /// Google's `Retry-After` when it gives one (at most ``maxRetryAfterSeconds``), else
  /// ``firstBackoffMs`` doubling up to ``maxBackoffMs``. Either is stretched by `jitter` (0 up to
  /// 1, random in the apps) by up to half, so devices and calls that hit the limit together don't
  /// come back together.
  public static func backoffMs(strike: Int, retryAfterSeconds: Double?, jitter: Double) -> Int64 {
    let base: Double
    if let retryAfterSeconds, retryAfterSeconds >= 0 {
      base = min(retryAfterSeconds, maxRetryAfterSeconds) * 1000
    } else {
      let doublings = max(0, min(strike - 1, 16))
      base = min(Double(maxBackoffMs), Double(firstBackoffMs) * pow(2, Double(doublings)))
    }
    let spread = min(max(jitter, 0), 1)
    return Int64((base * (1 + spread / 2) + 0.5).rounded(.down))
  }

  /// whether a call that just hit a usage limit on try `attempt` (0 for the first) is tried again:
  /// a read up to ``readRetries`` times; a write never here, since the offline queue retries it.
  public static func retriesAfterLimit(isRead: Bool, attempt: Int) -> Bool {
    isRead && attempt < readRetries
  }

  /// when saved-copy reads may go again after a usage limit whose pause ends at `pausedUntil`.
  public static func savingHeldUntil(_ pausedUntil: Int64) -> Int64 {
    pausedUntil + savingHoldMs
  }

  /// the next turn.
  ///
  /// None while ``maxConcurrent`` run, or until a pause ends (`pausedUntil` after `now`); else the
  /// most urgent waiting call, the earliest among equals. A saved-copy read (`saving`) yields to
  /// every other call, waiting or running, runs at most ``maxSaving`` at once, starts at least
  /// ``savingSpacingMs`` after the one before, and waits out the hold after a usage limit.
  public static func nextCall(_ waiting: [WaitingCall], state: PaceState, now: Int64) -> PaceTurn {
    if waiting.isEmpty || state.running >= maxConcurrent {
      return PaceTurn(id: nil, wakeAt: nil)
    }
    if state.pausedUntil > now { return PaceTurn(id: nil, wakeAt: state.pausedUntil) }
    var best = waiting[0]
    for call in waiting.dropFirst()
    where call.priority.rank < best.priority.rank
      || (call.priority.rank == best.priority.rank && call.order < best.order)
    {
      best = call
    }
    if best.priority != .saving { return PaceTurn(id: best.id, wakeAt: nil) }
    if state.running > state.runningSaving || state.runningSaving >= maxSaving {
      return PaceTurn(id: nil, wakeAt: nil)
    } else {
      let ready = max(state.savingStartedAt + savingSpacingMs, state.savingHeldUntil)
      return ready > now ? PaceTurn(id: nil, wakeAt: ready) : PaceTurn(id: best.id, wakeAt: nil)
    }
  }

  /// whether the app shows itself offline after `event`, given whether it did before.
  public static func offlineAfter(_ offline: Bool, event: ConnectionEvent) -> Bool {
    switch event {
    case .answered, .networkUp: false
    case .unanswered, .networkDown: true
    case .timedOut: offline
    }
  }
}
