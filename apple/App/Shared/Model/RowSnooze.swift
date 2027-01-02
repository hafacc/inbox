import Foundation
import InboxCore

/// where a row stands with its snooze, with the wake time the row shows: InboxCore's
/// `SnoozeStatus` (a newer inbox message wakes a thread early, then it reads as not snoozed).
enum RowSnooze: Hashable {
  /// no snooze, or one a newer message ended.
  case none
  /// snoozed until this time.
  case snoozed(Date)
  /// its snooze ended at this time.
  case lapsed(Date)

  /// a thread's state from its snooze doc at `now`; `woken` when newer inbox mail came.
  static func thread(_ doc: ThreadSnoozeDoc?, now: Date, woken: Bool) -> RowSnooze {
    let snooze = doc?.snoozeDoc()
    let status = ThreadSnooze.snoozeStatus(snooze, now: now.epochMs, hasNewerMessage: woken)
    return row(status, until: snooze?.snoozeUntil)
  }

  /// a list row's state from its status and wake time (epoch milliseconds).
  static func row(_ status: SnoozeStatus, until: Int64?) -> RowSnooze {
    guard let until else { return .none }
    switch status {
    case .snoozed: return .snoozed(Date(epochMs: until))
    case .lapsed: return .lapsed(Date(epochMs: until))
    case .none, .woken: return .none
    }
  }

  /// a todo's state from its wake time at `now`.
  static func todo(_ todo: Todo, now: Date) -> RowSnooze {
    guard todo.state == .active, let until = todo.snoozeUntil,
      let epoch = LocalTime.toEpoch(until)
    else { return .none }
    if TodoRules.isSnoozed(todo, now: now.epochMs) {
      return .snoozed(Date(epochMs: epoch))
    } else {
      return .lapsed(Date(epochMs: epoch))
    }
  }

  /// whether it is snoozed now.
  var isSnoozed: Bool {
    if case .snoozed = self { true } else { false }
  }

  /// the wake time of a snoozed row.
  var wakeDate: Date? {
    if case .snoozed(let date) = self { date } else { nil }
  }
}
