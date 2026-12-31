import Foundation
import InboxCore

/// the rows the snooze and schedule sheets offer, from the learned counts: InboxCore's
/// `SnoozeSuggest` and `SendSuggest`, with SF Symbols matching Android's icons.
enum TimeChoices {
  /// the SF Symbol of a suggestion's icon.
  static func symbol(_ icon: SnoozeRowIcon) -> String {
    switch icon {
    case .offset: "clock"
    case .todayDay: "sun.max"
    case .todayNight: "moon.stars"
    case .tomorrow: "sunrise"
    case .days: "calendar"
    case .weekday: "briefcase"
    case .monthly: "calendar.badge.checkmark"
    }
  }

  /// the SF Symbol of the "Last" row.
  static let lastSymbol = "clock.arrow.circlepath"
  /// the SF Symbol of the row that opens the date and time picker.
  static let pickSymbol = "calendar.badge.clock"

  /// the snooze sheet's rows at `now`: the learned suggestions in time order, then the last
  /// custom time while it is ahead.
  static func snooze(stats: SnoozeDevicePartition, now: Date) -> [TimeChoice] {
    let partitions = [stats]
    let rows = SnoozeSuggest.shownRows(SnoozeSuggest.rankDeep(partitions, now.epochMs))
    var choices = rows.map { row in
      TimeChoice(
        id: row.keyId, label: row.text, symbol: symbol(row.icon), date: Date(epochMs: row.time),
        learnAt: Date(epochMs: row.time), chosenAt: Date(epochMs: row.time), source: .suggestion,
        keyId: row.keyId)
    }
    if let last = SnoozeSuggest.lastRow(partitions, now.epochMs, rows) {
      choices.append(lastChoice(last))
    }
    return choices
  }

  /// the schedule sheet's rows at `now`: learned send times and the defaults, each moved by the
  /// "Vary scheduled send times" setting with `seed`, then the last custom time.
  static func send(
    stats: SnoozeDevicePartition, settings: AccountSettings, now: Date, seed: Int64
  ) -> [TimeChoice] {
    let partitions = [stats]
    let rows = SendSuggest.sendRows(partitions, now.epochMs)
    let times = rows.map(\.time)
    let vary = SendSuggest.varySetting(settings.fields)
    let shifted =
      vary.enabled
      ? SendSuggest.varySendTimes(
        times, now.epochMs, SendSuggest.seededRandom(seed), vary.maxMinutes)
      : SendSuggest.unvariedSendTimes(times)
    var choices = zip(rows, shifted).map { row, time in
      TimeChoice(
        id: row.keyId, label: row.text, symbol: symbol(row.icon), date: Date(epochMs: time.sendAt),
        learnAt: Date(epochMs: time.chosenAt), chosenAt: Date(epochMs: time.chosenAt),
        source: .suggestion, keyId: row.keyId, learned: row.learned)
    }
    let snoozeRows = rows.map { row in
      SnoozeRow(time: row.time, text: row.text, icon: row.icon, keyId: row.keyId, score: row.score)
    }
    if let last = SnoozeSuggest.lastRow(partitions, now.epochMs, snoozeRows) {
      choices.append(lastChoice(last))
    }
    return choices
  }

  private static func lastChoice(_ last: SnoozeLastRow) -> TimeChoice {
    let date = Date(epochMs: last.time)
    return TimeChoice(
      id: "last", label: last.text, symbol: lastSymbol, date: date, learnAt: date, chosenAt: date,
      source: .last, keyId: nil)
  }

  /// a time picked by hand.
  static func custom(_ date: Date) -> TimeChoice {
    TimeChoice(
      id: "custom", label: "", symbol: pickSymbol, date: date, learnAt: date, chosenAt: nil,
      source: .custom, keyId: nil)
  }

  /// the learned clock times the date picker offers for one tap, in clock order.
  static func quickTimes(stats: SnoozeDevicePartition, now: Date) -> [SnoozeQuickTime] {
    SnoozeSuggest.quickTimes([stats], now.epochMs)
  }

  /// `clockMinutes` on the calendar date of `day`, as typing that time would give.
  static func quickTime(_ clockMinutes: Int, on day: Date) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let parts = calendar.dateComponents([.year, .month, .day], from: day)
    guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else {
      return nil
    }
    let ymd = String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    return SnoozeSuggest.quickTimeEpoch(ymd, clockMinutes).map(Date.init(epochMs:))
  }
}
