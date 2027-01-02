import Foundation

/// an item's snooze end as stored: a local `YYYY-MM-DDTHH:mm:ss`, read in the device's zone.
public struct SnoozeEnd: Sendable, Hashable {
  /// the snoozed item: a Gmail thread id, or a todo's ``SnoozeReminders/todoItemId(_:)``.
  public let itemId: String
  /// when the snooze ends, local wall time.
  public let until: String

  /// a snooze end from its fields.
  public init(itemId: String, until: String) {
    self.itemId = itemId
    self.until = until
  }

  /// when the snooze ends in `timeZone`, epoch milliseconds.
  public func endsAt(_ timeZone: TimeZone) -> Int64 {
    LocalTime.toEpoch(until, timeZone: timeZone) ?? 0
  }
}

/// what a snooze check found: the snoozes to notify about, and the one to wait on next.
public struct SnoozeCheck: Sendable, Hashable {
  /// snoozes that ended after the last check and by now, earliest first.
  public let ended: [SnoozeEnd]
  /// the earliest snooze still ahead, or nil when none is.
  public let next: SnoozeEnd?
}

/// when the last snooze check ran, and the zone the phone was in then.
public struct LastCheck: Sendable, Hashable {
  /// when it ran, epoch milliseconds.
  public let at: Int64
  /// the phone's zone at the time.
  public let timeZone: TimeZone

  /// a last check from its fields.
  public init(at: Int64, timeZone: TimeZone) {
    self.at = at
    self.timeZone = timeZone
  }
}

/// what a phone's notification for an ended snooze says.
public struct SnoozeEndedContent: Sendable, Hashable {
  /// the title.
  public let title: String
  /// the text under it.
  public let body: String
}

/// notifying on the phone when a snooze ends (docs/design.md "Notifications"), as Android's
/// `core/notify/SnoozeReminders.kt`.
public enum SnoozeReminders {
  private static let todoPrefix = "todo:"

  /// the snooze item id of a todo: `todo:` and its id, apart from Gmail's thread ids.
  public static func todoItemId(_ todoId: String) -> String { todoPrefix + todoId }

  /// the todo a snooze item id names, or nil when it names a thread.
  public static func todoId(of itemId: String) -> String? {
    itemId.hasPrefix(todoPrefix) ? String(itemId.dropFirst(todoPrefix.count)) : nil
  }

  private static func ordered(_ one: SnoozeEnd, _ other: SnoozeEnd, _ zone: TimeZone) -> Bool {
    let (left, right) = (one.endsAt(zone), other.endsAt(zone))
    return left != right ? left < right : one.itemId < other.itemId
  }

  /// sort `ends` for a check at `now`.
  ///
  /// those that ended after the previous check `since` are due a notification (none on the first
  /// check, when `since` is nil), and the earliest still ahead is the one to wait on. After a zone
  /// change, "ended since" goes by wall time: a snooze ended when its wall time lies after the old
  /// check's wall time (in the old zone) and by now's, so flying east skips none and flying west
  /// repeats none.
  public static func checkSnoozes(
    _ ends: [SnoozeEnd], since: LastCheck?, now: Int64, timeZone: TimeZone
  ) -> SnoozeCheck {
    let ended: [SnoozeEnd]
    if let since {
      if since.timeZone.identifier == timeZone.identifier {
        ended = ends.filter { end in
          let at = end.endsAt(timeZone)
          return at > since.at && at <= now
        }
      } else {
        let from = LocalTime.toIso(since.at, timeZone: since.timeZone)
        let until = LocalTime.toIso(now, timeZone: timeZone)
        ended = ends.filter { $0.until > from && $0.until <= until }
      }
    } else {
      ended = []
    }
    let ahead = ends.filter { $0.endsAt(timeZone) > now }
    return SnoozeCheck(
      ended: ended.sorted { ordered($0, $1, timeZone) },
      next: ahead.min { ordered($0, $1, timeZone) })
  }

  /// a todo's snooze end, or nil when it has none to wait on: deleted, done, or never snoozed.
  ///
  /// One whose snooze already passed still has one (the time it woke), as threads do.
  public static func todoSnoozeEnd(_ todo: Todo) -> SnoozeEnd? {
    if !todo.deleted, todo.state != .done, let until = todo.snoozeUntil {
      return SnoozeEnd(itemId: todoItemId(todo.id), until: until)
    } else {
      return nil
    }
  }

  /// the notification for a thread whose snooze ended, from the thread as last seen: its subject
  /// ("Encrypted message" when it travels inside, "(no subject)" when unknown), then "Back from
  /// snooze" and its newest sender.
  public static func threadEndedContent(
    subject: String?, encrypted: Bool, sender: String?
  ) -> SnoozeEndedContent {
    let shown = encrypted ? "" : (subject ?? "")
    let title = shown.isEmpty ? (encrypted ? "Encrypted message" : "(no subject)") : shown
    let from = (sender ?? "").isEmpty ? "Someone" : sender ?? ""
    return SnoozeEndedContent(title: title, body: "Back from snooze · \(from)")
  }

  /// the notification for a todo whose snooze ended: its text, markers removed, and "Back from
  /// snooze".
  public static func todoEndedContent(text: String) -> SnoozeEndedContent {
    let plain = InlineStyles.plainText(text).trimmingCharacters(in: .whitespacesAndNewlines)
    return SnoozeEndedContent(title: plain.isEmpty ? "Todo" : plain, body: "Back from snooze")
  }
}
