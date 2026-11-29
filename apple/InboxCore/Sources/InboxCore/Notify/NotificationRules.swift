import Foundation

/// what the app knows of a notified thread, for ``NotificationRules/mailNotificationStale(arrivedAt:thread:snoozed:)``.
public struct NotifiedThread: Sendable, Hashable {
  /// when its newest message arrived, epoch milliseconds.
  public let lastDate: Int64
  /// whether it is in the inbox.
  public let inInbox: Bool
  /// whether it has unread mail.
  public let unread: Bool

  /// a notified thread from its fields.
  public init(lastDate: Int64, inInbox: Bool, unread: Bool) {
    self.lastDate = lastDate
    self.inInbox = inInbox
    self.unread = unread
  }
}

/// the server's ask to clear notifications about threads read or taken out of the inbox
/// elsewhere.
public struct ClearPush: Sendable, Hashable {
  /// the account it is for.
  public let account: String
  /// gmail thread ids.
  public let threadIds: [String]

  /// a clear push from its fields.
  public init(account: String, threadIds: [String]) {
    self.account = account
    self.threadIds = threadIds
  }
}

/// when a notification goes and what its Snooze button picks, as Android core's
/// `notify/NotificationRules.kt`.
public enum NotificationRules {
  /// read a clear push's data (`functions/src/lib/notification.ts`); nil when it isn't one.
  public static func parseClear(_ data: [String: String]) -> ClearPush? {
    if data["kind"] == "clear" {
      let threadIds = (data["threadIds"] ?? "").split(
        separator: ",", omittingEmptySubsequences: false
      )
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      return threadIds.isEmpty
        ? nil : ClearPush(account: data["account"] ?? "", threadIds: threadIds)
    } else {
      return nil
    }
  }

  private static let weekdaysShort = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

  /// whether a new-mail notification posted for mail that arrived at `arrivedAt` (epoch ms) no
  /// longer applies, by what the app knows of its thread.
  ///
  /// read, out of the inbox, or snoozed. A `thread` older than that mail (from before it came) says
  /// nothing either way.
  public static func mailNotificationStale(
    arrivedAt: Int64, thread: NotifiedThread?, snoozed: Bool
  ) -> Bool {
    if let thread, thread.lastDate >= arrivedAt {
      return snoozed || !thread.inInbox || !thread.unread
    } else {
      return false
    }
  }

  /// the time a notification's Snooze picks: the first time the snooze sheet shows from `stats`
  /// — its first suggestion, else its last custom time, else the time its picker opens on (the
  /// strongest quick time on the picker's first day when still ahead, else the next quarter
  /// hour).
  public static func notificationSnoozeTime(
    stats: SnoozeDevicePartition, now: Int64, timeZone: TimeZone = .current
  ) -> Int64 {
    let partitions = [stats]
    let suggestions = SnoozeSuggest.shownRows(
      SnoozeSuggest.rankDeep(partitions, now, timeZone: timeZone))
    if let first = suggestions.first {
      return first.time
    } else if let last = SnoozeSuggest.lastRow(partitions, now, suggestions, timeZone: timeZone) {
      return last.time
    } else {
      let date = SnoozeSuggest.defaultCustomDate(now, timeZone: timeZone)
      let clockMinutes = SnoozeSuggest.customClockMinutes(
        SnoozeSuggest.quickTimes(partitions, now), dateYmd: date, now: now, timeZone: timeZone)
      return SnoozeSuggest.quickTimeEpoch(date, clockMinutes, timeZone: timeZone) ?? now
    }
  }

  /// the Snooze button's caption for `epoch`: the time for today, else the weekday and time.
  public static func snoozeActionLabel(_ epoch: Int64, now: Int64, timeZone: TimeZone = .current)
    -> String
  {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let target = Date(timeIntervalSince1970: TimeInterval(epoch) / 1000)
    let today = Date(timeIntervalSince1970: TimeInterval(now) / 1000)
    let clock = SnoozeSuggest.formatClock(epoch, timeZone: timeZone)
    if calendar.isDate(target, inSameDayAs: today) {
      return "Snooze until \(clock)"
    } else {
      let weekday = calendar.component(.weekday, from: target)
      return "Snooze until \(weekdaysShort[weekday - 1]) \(clock)"
    }
  }
}
