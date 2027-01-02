import Foundation

/// the parts of an outbox doc that decide whether the Outbox is listed.
public struct OutboxTiming: Sendable, Hashable, Codable {
  /// `waiting`, `sending`, `retrying`, `blocked`, `sent` or `failed`.
  public let status: String
  /// when it goes, epoch milliseconds.
  public let sendAt: Int64

  /// make a timing from its status and send time.
  public init(status: String, sendAt: Int64) {
    self.status = status
    self.sendAt = sendAt
  }
}

/// one schedule-send suggestion.
public struct SendRow: Sendable, Hashable {
  /// when it sends, epoch milliseconds, before any shift.
  public let time: Int64
  /// label without its time, such as "Tomorrow morning".
  public let text: String
  /// icon, as for snooze rows.
  public let icon: SnoozeRowIcon
  /// engine key, passed back to `SnoozeSuggest.commit` as `pickedKey`.
  public let keyId: String
  /// learned weight; 0 for a default.
  public let score: Double
  /// whether it came from the user's history rather than the defaults.
  public let learned: Bool
}

/// a suggestion as offered: the time the user chose and the time it will actually send.
public struct SendShiftedTime: Sendable, Hashable {
  /// the unshifted suggestion; the only time that feeds `sendStats`.
  public let chosenAt: Int64
  /// what the menu shows and `outbox.sendAt` holds.
  public let sendAt: Int64
}

/// "Vary scheduled send times" as stored in `users/{uid}.settings`.
public struct SendVarySetting: Sendable, Hashable {
  /// whether suggested times are shifted.
  public let enabled: Bool
  /// largest shift either way, whole minutes in 1 to 30.
  public let maxMinutes: Int
}

/// learned schedule-send suggestions (`shared/src/send-suggest.ts`): the snooze engine's keys,
/// counts and ranking (`SnoozeSuggest`), fed by their own stats doc, with send-shaped defaults and
/// the "Vary scheduled send times" shift.
public enum SendSuggest {
  private static let minuteMs: Int64 = 60_000

  /// rows the schedule-send menu shows, above the last custom time and "Pick date & time".
  public static let sendShownRows = 4

  /// built-in suggestions, in priority order: next 08:00, next 13:00, Monday 08:00.
  public static let sendDefaultKeys = ["D0@0800", "D0@1300", "Wd1@0800"]

  /// a default is left out when another row lands closer than this.
  public static let defaultGapMs: Int64 = 30 * minuteMs

  /// how long undo send waits before the message goes; never varied.
  public static let undoSendDelayMs: Int64 = 10_000

  /// how long after its send time a message may stay unsent before the Outbox is listed.
  public static let outboxGraceMs: Int64 = 20_000

  /// default largest shift, in whole minutes either way, for "Vary scheduled send times".
  public static let defaultMaxShiftMinutes = 10

  /// smallest largest shift the setting's slider offers.
  public static let minMaxShiftMinutes = 1

  /// biggest largest shift the setting's slider offers.
  public static let maxMaxShiftMinutes = 30

  /// a shifted time must still be at least this far ahead of now.
  private static let minLeadMs = minuteMs

  /// label of the menu item that opens the date and time picker.
  public static let pickDateTimeLabel = "Pick date & time…"

  /// when the Outbox should be listed in the menu: `now` if it should be now, the later moment it
  /// will be if nothing changes, or nil while nothing is held up.
  ///
  /// A send that goes through undo send and then out at once never lists it. Something failed,
  /// blocked or retrying lists it at once; a send scheduled past the undo delay lists it at once;
  /// one still unsent `outboxGraceMs` after its time lists it then.
  public static func outboxShownAt(_ docs: some Sequence<OutboxTiming>, now: Int64) -> Int64? {
    var earliest: Int64?
    for doc in docs where doc.status != "sent" {
      let heldUp =
        doc.status == "failed" || doc.status == "blocked" || doc.status == "retrying"
        || doc.sendAt - now > undoSendDelayMs
      let at = heldUp ? now : max(now, doc.sendAt + outboxGraceMs)
      if earliest.map({ current in at < current }) ?? true { earliest = at }
    }
    return earliest
  }

  /// read the vary setting from `users/{uid}.settings`: `varySendTimes` is on unless it is exactly
  /// `false`; `varySendMaxMinutes` is rounded and clamped to 1 to 30, and anything that isn't a
  /// finite number reads as 10.
  public static func varySetting(_ settings: [String: JSONValue]?) -> SendVarySetting {
    let enabled = settings?["varySendTimes"] != .bool(false)
    let maxMinutes: Int
    if let stored = settings?["varySendMaxMinutes"]?.doubleValue, stored.isFinite {
      maxMinutes = Int(
        min(
          Double(maxMaxShiftMinutes),
          max(Double(minMaxShiftMinutes), WallClock.round(stored))))
    } else {
      maxMinutes = defaultMaxShiftMinutes
    }
    return SendVarySetting(enabled: enabled, maxMinutes: maxMinutes)
  }

  /// firestore path of the learned send-time counts: `users/{uid}/meta/sendStats`.
  public static func sendStatsPath(_ uid: String) -> [String] {
    ["users", uid, "meta", "sendStats"]
  }

  /// the schedule-send menu's rows.
  ///
  /// Learned rows come first in the engine's greedy order; the defaults in `sendDefaultKeys` fill
  /// the remaining places, skipping any that would land within `defaultGapMs` of a row already
  /// taken. The result is in time order. Labels and icons are the snooze menu's.
  public static func sendRows(
    _ partitions: [SnoozeDevicePartition], _ now: Int64, _ count: Int = sendShownRows,
    timeZone: TimeZone = .current
  ) -> [SendRow] {
    var rows = SnoozeSuggest.rankDeep(partitions, now, count, timeZone: timeZone).map { row in
      SendRow(
        time: row.time, text: row.text, icon: row.icon, keyId: row.keyId, score: row.score,
        learned: true)
    }
    for keyId in sendDefaultKeys {
      if rows.count >= count { break }
      guard let time = SnoozeSuggest.resolveKey(keyId, now, timeZone: timeZone) else { continue }
      if rows.contains(where: { row in abs(row.time - time) < defaultGapMs }) { continue }
      rows.append(
        SendRow(
          time: time, text: SnoozeSuggest.labelParts(keyId, time, now, timeZone: timeZone).text,
          icon: SnoozeSuggest.rowIcon(keyId, time, now, timeZone: timeZone), keyId: keyId,
          score: 0, learned: false))
    }
    return rows.enumerated()
      .sorted { left, right in
        left.element.time != right.element.time
          ? left.element.time < right.element.time : left.offset < right.offset
      }
      .map(\.element)
  }

  /// the shift for one uniform draw in [0, 1): a whole number of minutes in -max to -1 or 1 to max,
  /// never 0.
  ///
  /// The 2·max choices split [0, 1) evenly and map in order.
  public static func shiftMinutes(_ unit: Double, _ maxMinutes: Int = defaultMaxShiftMinutes)
    -> Int
  {
    let choices = 2 * maxMinutes
    let index = Int(min(Double(choices - 1), max(0, (unit * Double(choices)).rounded(.down))))
    return index < maxMinutes ? index - maxMinutes : index - maxMinutes + 1
  }

  /// shift each suggested time by up to `maxMinutes` either way, drawing one number from `random`
  /// per time, in order.
  ///
  /// A backward shift that would leave less than a minute before sending flips forward instead.
  public static func varySendTimes(
    _ times: [Int64], _ now: Int64, _ random: () -> Double,
    _ maxMinutes: Int = defaultMaxShiftMinutes
  ) -> [SendShiftedTime] {
    times.map { chosenAt in
      var minutes = shiftMinutes(random(), maxMinutes)
      if chosenAt + Int64(minutes) * minuteMs <= now + minLeadMs {
        minutes = abs(minutes)
      }
      return SendShiftedTime(chosenAt: chosenAt, sendAt: chosenAt + Int64(minutes) * minuteMs)
    }
  }

  /// the same times unshifted, for when the setting is off.
  public static func unvariedSendTimes(_ times: [Int64]) -> [SendShiftedTime] {
    times.map { time in SendShiftedTime(chosenAt: time, sendAt: time) }
  }

  /// a seeded random source (mulberry32) returning numbers in [0, 1).
  ///
  /// Seed it once per menu opening so the shown times hold still while the menu is open.
  public static func seededRandom(_ seed: Int64) -> () -> Double {
    var state = UInt32(truncatingIfNeeded: seed)
    return {
      state &+= 0x6D2B_79F5
      var mixed = state
      mixed = (mixed ^ (mixed >> 15)) &* (mixed | 1)
      mixed ^= mixed &+ ((mixed ^ (mixed >> 7)) &* (mixed | 61))
      return Double(mixed ^ (mixed >> 14)) / 4_294_967_296
    }
  }
}
