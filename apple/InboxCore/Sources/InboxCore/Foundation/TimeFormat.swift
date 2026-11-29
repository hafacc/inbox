import Foundation

/// dates and sizes as lists, headers and wake times show them, 24-hour, in a zone
/// (`shared/src/time-format.ts`).
public enum TimeFormat {
  private static let weekdaysShort = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  private static let weekdaysLong = [
    "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
  ]

  private struct LocalParts {
    let year: Int
    let month: Int
    let day: Int
    let weekday: Int
    let hour: Int
    let minute: Int
  }

  private static func calendar(_ timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  private static func date(_ epoch: Int64) -> Date {
    Date(timeIntervalSince1970: TimeInterval(epoch) / 1000)
  }

  private static func parts(_ epoch: Int64, _ timeZone: TimeZone) -> LocalParts {
    let components = calendar(timeZone).dateComponents(
      [.year, .month, .day, .weekday, .hour, .minute], from: date(epoch))
    return LocalParts(
      year: components.year ?? 0, month: components.month ?? 1, day: components.day ?? 1,
      weekday: components.weekday ?? 1, hour: components.hour ?? 0, minute: components.minute ?? 0)
  }

  /// format a time as 24-hour `HH:mm` in the zone.
  public static func formatClock(_ epoch: Int64, timeZone: TimeZone = .current) -> String {
    let local = parts(epoch, timeZone)
    return "\(Format.zeroPad(local.hour)):\(Format.zeroPad(local.minute))"
  }

  /// the local midnight starting the day of `epoch`, epoch milliseconds.
  public static func startOfDay(_ epoch: Int64, timeZone: TimeZone = .current) -> Int64 {
    let start = calendar(timeZone).startOfDay(for: date(epoch))
    return Int64((start.timeIntervalSince1970 * 1000).rounded())
  }

  /// count whole calendar days from the day of `from` to that of `to` (negative when earlier).
  public static func dayDistance(from: Int64, to: Int64, timeZone: TimeZone = .current) -> Int {
    let zoned = calendar(timeZone)
    let fromDay = zoned.startOfDay(for: date(from))
    let toDay = zoned.startOfDay(for: date(to))
    return zoned.dateComponents([.day], from: fromDay, to: toDay).day ?? 0
  }

  private static func shortDate(_ local: LocalParts) -> String {
    "\(Format.monthAbbreviations[local.month - 1]) \(local.day)"
  }

  private static func shortDateYear(_ local: LocalParts) -> String {
    "\(shortDate(local)), \(local.year)"
  }

  /// format a list row's date: `HH:mm` today, `Oct 28` this year, `Oct 28, 2025` before.
  public static func formatListDate(_ epoch: Int64, now: Int64, timeZone: TimeZone = .current)
    -> String
  {
    let local = parts(epoch, timeZone)
    if dayDistance(from: epoch, to: now, timeZone: timeZone) == 0 {
      return formatClock(epoch, timeZone: timeZone)
    } else if local.year == parts(now, timeZone).year {
      return shortDate(local)
    } else {
      return shortDateYear(local)
    }
  }

  /// format a message header's date: `Today 08:47`, `Yesterday 08:47`, `Oct 30, 08:47`,
  /// `Oct 30, 2025, 08:47`.
  public static func formatMessageDate(
    _ epoch: Int64, now: Int64, timeZone: TimeZone = .current
  ) -> String {
    let local = parts(epoch, timeZone)
    let distance = dayDistance(from: epoch, to: now, timeZone: timeZone)
    let clock = formatClock(epoch, timeZone: timeZone)
    if distance == 0 {
      return "Today \(clock)"
    } else if distance == 1 {
      return "Yesterday \(clock)"
    } else if local.year == parts(now, timeZone).year {
      return "\(shortDate(local)), \(clock)"
    } else {
      return "\(shortDateYear(local)), \(clock)"
    }
  }

  /// format a wake time: `20:30` today, `Tue 09:00` within a week, `Nov 19 09:00` later.
  public static func formatWakeTime(_ epoch: Int64, now: Int64, timeZone: TimeZone = .current)
    -> String
  {
    let local = parts(epoch, timeZone)
    let distance = dayDistance(from: now, to: epoch, timeZone: timeZone)
    let clock = formatClock(epoch, timeZone: timeZone)
    if distance == 0 {
      return clock
    } else if distance > 0 && distance < 7 {
      return "\(weekdaysShort[local.weekday - 1]) \(clock)"
    } else {
      return "\(shortDate(local)) \(clock)"
    }
  }

  /// the amber marker on a thread whose snooze ended: `Snoozed · back at 09:00`.
  public static func lapsedMarker(_ snoozeUntil: Int64, now: Int64, timeZone: TimeZone = .current)
    -> String
  {
    let distance = dayDistance(from: snoozeUntil, to: now, timeZone: timeZone)
    if distance == 0 {
      return "Snoozed · back at \(formatClock(snoozeUntil, timeZone: timeZone))"
    } else {
      return "Snoozed · back \(formatWakeTimePast(snoozeUntil, now: now, timeZone: timeZone))"
    }
  }

  private static func formatWakeTimePast(_ epoch: Int64, now: Int64, timeZone: TimeZone)
    -> String
  {
    let local = parts(epoch, timeZone)
    let distance = dayDistance(from: epoch, to: now, timeZone: timeZone)
    let clock = formatClock(epoch, timeZone: timeZone)
    if distance == 1 {
      return "yesterday at \(clock)"
    } else if distance < 7 {
      return "\(weekdaysLong[local.weekday - 1]) at \(clock)"
    } else {
      return "\(shortDate(local)) at \(clock)"
    }
  }

  /// format a time for the picker's summary line: `Sat, Nov 7 at 10:00`.
  public static func formatPickedTime(_ epoch: Int64, timeZone: TimeZone = .current) -> String {
    let local = parts(epoch, timeZone)
    let clock = formatClock(epoch, timeZone: timeZone)
    return "\(weekdaysShort[local.weekday - 1]), \(shortDate(local)) at \(clock)"
  }

  /// format a file size: `412 B`, `412 KB` (rounded), `1.3 MB` (one decimal).
  public static func formatSize(_ bytes: Int64) -> String {
    // `Math.round`: halves go up.
    let kilobytes = Int64((Double(bytes) / 1024 + 0.5).rounded(.down))
    if bytes < 1024 {
      return "\(bytes) B"
    } else if kilobytes < 1024 {
      return "\(kilobytes) KB"
    } else {
      // `toFixed(1)` of bytes / 2^20, which is exact: tenths rounded half up.
      let tenths = (bytes * 10 + (1 << 19)) >> 20
      return "\(tenths / 10).\(tenths % 10) MB"
    }
  }
}
