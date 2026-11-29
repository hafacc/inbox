import Foundation

/// where a check's history scan starts, and whether it goes on with the scan cut short before.
public struct ScanStart: Sendable, Hashable, Codable {
  /// the history id the scan reads from.
  public let start: String
  /// whether it goes on from the earlier scan's next page, keeping what that one read.
  public let resume: Bool

  /// make a scan start from where it reads and whether it resumes.
  public init(start: String, resume: Bool) {
    self.start = start
    self.resume = resume
  }
}

/// how long an ended snooze still counts, and the check for newer mail on snoozed threads
/// (`shared/src/wake.ts`).
public enum Wake {
  /// how long after a snooze ends the thread still sorts by that end, shows in the inbox and is
  /// checked, in milliseconds.
  public static let lapseWindowMs: Int64 = 7 * 24 * 60 * 60 * 1000

  /// whether a snooze (epoch ms, or nil for none) is still ahead or ended within
  /// ``lapseWindowMs``.
  public static func inLapseWindow(_ snoozeUntil: Int64?, now: Int64) -> Bool {
    if let snoozeUntil {
      return snoozeUntil > now - lapseWindowMs
    } else {
      return false
    }
  }

  /// whether a snooze ended within ``lapseWindowMs``, so the thread is back in the inbox.
  public static func recentlyLapsed(_ snoozeUntil: Int64?, now: Int64) -> Bool {
    if let snoozeUntil {
      return snoozeUntil <= now && inLapseWindow(snoozeUntil, now: now)
    } else {
      return false
    }
  }

  /// compare two Gmail history ids, which are decimal strings too long for a double: `-1`, `0`
  /// or `1`.
  public static func compareHistoryIds(_ left: String, _ right: String) -> Int {
    let leftDigits = significantDigits(left)
    let rightDigits = significantDigits(right)
    if leftDigits.count != rightDigits.count {
      return leftDigits.count < rightDigits.count ? -1 : 1
    } else if leftDigits == rightDigits {
      return 0
    } else {
      return leftDigits.lexicographicallyPrecedes(rightDigits) ? -1 : 1
    }
  }

  private static func significantDigits(_ id: String) -> [UInt8] {
    let digits = Array(JavaScriptText.trim(id).utf8)
    return Array(digits.drop { digit in digit == UInt8(ascii: "0") })
  }

  /// the lowest of some history ids, or nil when there are none.
  public static func lowestHistoryId(_ ids: some Sequence<String>) -> String? {
    var lowest: String?
    for id in ids {
      if let current = lowest, compareHistoryIds(id, current) >= 0 { continue }
      lowest = id
    }
    return lowest
  }

  /// where the scan for newer mail on threads snoozed at `watermarks` (thread id to history id)
  /// starts, given where a scan cut short by its page limit started (nil when none was).
  ///
  /// That scan goes on while it started at or below every watermark; otherwise a new one starts at
  /// the lowest. Nil when there is nothing to check.
  public static func scanStart(_ watermarks: [String: String], unfinishedStart: String?)
    -> ScanStart?
  {
    guard let lowest = lowestHistoryId(watermarks.values) else { return nil }
    if let unfinishedStart, compareHistoryIds(unfinishedStart, lowest) <= 0 {
      return ScanStart(start: unfinishedStart, resume: true)
    } else {
      return ScanStart(start: lowest, resume: false)
    }
  }

  /// the threads a finished scan found newer mail on that it still speaks for.
  ///
  /// those whose watermark is the same now (`current`) as when the scan read it (`scanned`). A
  /// thread snoozed again meanwhile has a new watermark, so it stays snoozed until the next scan.
  public static func stillFound(
    _ found: Set<String>, scanned: [String: String], current: [String: String]
  ) -> Set<String> {
    found.filter { id in
      if let watermark = current[id] {
        return watermark == scanned[id]
      } else {
        return false
      }
    }
  }
}
