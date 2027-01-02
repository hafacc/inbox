// row swipes: when letting go acts, and what a swipe on a thread, todo or bundle does. Ported from
// shared/src/swipe.ts; runs shared/testdata/swipe-fixtures.json.

/// the side a swipe moves toward: start is rightward, end leftward.
public enum SwipeSide: String, Sendable, Hashable, Codable {
  /// rightward.
  case start
  /// leftward.
  case end
}

/// a thread's snooze status, as a row sees it.
public enum SwipeSnoozeStatus: String, Sendable, Hashable, Codable {
  /// not snoozed.
  case none
  /// snoozed.
  case snoozed
  /// its snooze lapsed.
  case lapsed
  /// woken.
  case woken
}

/// what a thread swipe looks at.
public struct ThreadSwipeRow: Sendable, Hashable, Codable {
  /// the thread's snooze status.
  public let status: SwipeSnoozeStatus
  /// whether the thread has the INBOX label.
  public let inInbox: Bool
  /// whether the thread is in spam or trash, which have their own actions.
  public let spamOrTrash: Bool
  /// whether the list is the Snoozed view.
  public let inSnoozedView: Bool

  /// a thread swipe row.
  public init(
    status: SwipeSnoozeStatus, inInbox: Bool, spamOrTrash: Bool, inSnoozedView: Bool
  ) {
    self.status = status
    self.inInbox = inInbox
    self.spamOrTrash = spamOrTrash
    self.inSnoozedView = inSnoozedView
  }
}

/// what a swipe on a thread does.
public enum ThreadSwipeAction: String, Sendable, Hashable, Codable {
  /// snooze.
  case snooze
  /// wake now.
  case wake
  /// done.
  case done
  /// move to inbox.
  case inbox
}

/// what a todo swipe looks at.
public struct TodoSwipeRow: Sendable, Hashable, Codable {
  /// whether the todo is done.
  public let done: Bool
  /// whether the todo is snoozed now.
  public let snoozed: Bool

  /// a todo swipe row.
  public init(done: Bool, snoozed: Bool) {
    self.done = done
    self.snoozed = snoozed
  }
}

/// what a swipe on a todo does.
public enum TodoSwipeAction: String, Sendable, Hashable, Codable {
  /// snooze.
  case snooze
  /// make active again.
  case reactivate
  /// done.
  case done
}

/// what a swipe on a bundle's row does.
public enum BundleSwipeAction: String, Sendable, Hashable, Codable {
  /// snooze every thread.
  case snooze
  /// mark every thread done.
  case done
}

/// swipe rules for list rows.
public enum Swipe {
  /// the share of a row's width a swipe crosses before letting go acts.
  public static let commitFraction = 0.4
  /// how fast (points per second) a swipe flung in its own direction acts wherever let go.
  public static let flingSpeed = 125.0

  /// how far a swipe on a row this wide goes before letting go acts.
  public static func commitThreshold(_ rowWidth: Double) -> Double {
    rowWidth * commitFraction
  }

  /// how far a swipe has come toward letting go acting, from 0 to 1.
  public static func swipeProgress(_ dx: Double, rowWidth: Double) -> Double {
    let threshold = commitThreshold(rowWidth)
    if threshold <= 0 {
      return 0
    } else {
      return min(1, abs(dx) / threshold)
    }
  }

  /// which side acts when a swipe is let go `dx` from rest, moving at `velocity` (rightward
  /// positive).
  ///
  /// A fling at least `flingSpeed` acts when it moves the way the row already went, and puts the
  /// row back when it moves the other way; slower, the row must be past `commitThreshold`.
  public static func committedSide(_ dx: Double, rowWidth: Double, velocity: Double) -> SwipeSide? {
    if dx == 0 { return nil }
    let side: SwipeSide = dx > 0 ? .start : .end
    if abs(velocity) >= flingSpeed {
      return (velocity > 0) == (dx > 0) ? side : nil
    } else {
      return abs(dx) >= commitThreshold(rowWidth) ? side : nil
    }
  }

  /// what a swipe on a thread does, or nil where that direction doesn't move.
  ///
  /// Rightward snoozes, or wakes a snoozed thread (any thread in the Snoozed view); leftward marks
  /// it done where Done applies, and elsewhere moves it to the inbox, but for a thread in spam or
  /// trash.
  public static func threadSwipeAction(_ side: SwipeSide, row: ThreadSwipeRow) -> ThreadSwipeAction?
  {
    let snoozed = row.inSnoozedView || row.status == .snoozed
    let canDone = snoozed || row.inInbox || row.status == .lapsed
    if side == .start {
      return snoozed ? .wake : .snooze
    } else if canDone {
      return .done
    } else {
      return row.spamOrTrash ? nil : .inbox
    }
  }

  /// what a swipe on a todo does, by the todo's own state wherever it is listed (search lists every
  /// state together).
  ///
  /// Rightward snoozes, or makes a done or snoozed todo active; leftward marks it done, or makes a
  /// done one active again. No swipe deletes.
  public static func todoSwipeAction(_ side: SwipeSide, row: TodoSwipeRow) -> TodoSwipeAction {
    if side == .start {
      return row.done || row.snoozed ? .reactivate : .snooze
    } else {
      return row.done ? .reactivate : .done
    }
  }

  /// what a swipe on a bundle's row, closed or open, does: rightward snoozes every thread and
  /// todo in it, leftward marks them all done.
  public static func bundleSwipeAction(_ side: SwipeSide) -> BundleSwipeAction {
    side == .start ? .snooze : .done
  }

  /// the name shown under a swiped bundle: its action with how many threads it acts on, as
  /// "Done · 14" or "Snooze · 10+".
  public static func bundleSwipeLabel(_ action: BundleSwipeAction, threads: String) -> String {
    "\(action == .done ? "Done" : "Snooze") · \(threads)"
  }
}
