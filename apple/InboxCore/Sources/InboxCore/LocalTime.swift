import Foundation

/// wall-clock times with no zone (`YYYY-MM-DDTHH:mm:ss`), as `snoozeUntil` is stored; each device
/// reads them in its own zone.
public enum LocalTime {
  /// the instant a local `YYYY-MM-DDTHH:mm:ss` names in `timeZone`, epoch ms; nil when it isn't one.
  ///
  /// A time a clock change skips moves forward by the gap; a repeated one takes the earlier instant.
  public static func toEpoch(_ iso: String, timeZone: TimeZone = .current) -> Int64? {
    guard let parts = parse(iso) else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let components = DateComponents(
      year: parts.year, month: parts.month, day: parts.day, hour: parts.hour,
      minute: parts.minute, second: parts.second)
    let dayBefore = DateComponents(year: parts.year, month: parts.month, day: parts.day - 1)
    guard
      let date = calendar.nextDate(
        after: calendar.date(from: dayBefore) ?? .distantPast,
        matching: components, matchingPolicy: .nextTimePreservingSmallerComponents,
        repeatedTimePolicy: .first)
    else { return nil }
    return Int64((date.timeIntervalSince1970 * 1000).rounded())
  }

  /// an instant (epoch ms) as a local `YYYY-MM-DDTHH:mm:ss` in `timeZone`, milliseconds dropped.
  public static func toIso(_ epoch: Int64, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let date = Date(timeIntervalSince1970: TimeInterval(epoch.floorDivided(by: 1000)))
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    return String(
      format: "%04d-%02d-%02dT%02d:%02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
  }

  /// whether a value is a local `YYYY-MM-DDTHH:mm:ss` naming a real date and time of day.
  public static func isLocalIso(_ value: String) -> Bool {
    parse(value) != nil
  }

  private struct Parts {
    var year: Int
    var month: Int
    var day: Int
    var hour: Int
    var minute: Int
    var second: Int
  }

  private static func parse(_ value: String) -> Parts? {
    let pattern = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})$/
    guard let match = value.wholeMatch(of: pattern),
      let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
      let hour = Int(match.4), let minute = Int(match.5), let second = Int(match.6)
    else { return nil }
    guard (1...12).contains(month), day >= 1, day <= daysInMonth(year: year, month: month),
      hour <= 23, minute <= 59, second <= 59
    else { return nil }
    return Parts(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
  }

  private static func daysInMonth(year: Int, month: Int) -> Int {
    if month == 2 {
      let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
      return leap ? 29 : 28
    } else {
      return [4, 6, 9, 11].contains(month) ? 30 : 31
    }
  }
}

extension Int64 {
  /// division rounding toward negative infinity, as JavaScript's `Math.floor(a / b)`.
  func floorDivided(by divisor: Int64) -> Int64 {
    let quotient = self / divisor
    return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? quotient - 1 : quotient
  }
}
