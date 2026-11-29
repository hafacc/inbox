import Foundation

/// JavaScript's local `Date` arithmetic in one zone, so ports of the shared TypeScript match it.
///
/// fields that overflow carry over, a time a clock change skips moves forward by the gap, and a
/// repeated one takes the earlier instant. Instants are epoch milliseconds.
struct WallClock: Sendable {
  /// a local date and time, as `getFullYear()` through `getMilliseconds()` and `getDay()` read it.
  struct Fields: Sendable, Hashable {
    let year: Int
    /// month, 0 for January, as JavaScript counts.
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let second: Int
    let millisecond: Int
    /// day of the week, 0 for Sunday.
    let weekday: Int
  }

  static let dayMs: Int64 = 86_400_000

  /// JavaScript's `Math.round`: halves round toward positive infinity.
  static func round(_ value: Double) -> Double {
    let floor = value.rounded(.down)
    return value - floor >= 0.5 ? floor + 1 : floor
  }

  /// `Math.round(value)` as a whole number.
  static func roundToInt(_ value: Double) -> Int {
    Int(round(value))
  }

  let timeZone: TimeZone

  /// the local fields of an instant.
  func fields(_ epoch: Int64) -> Fields {
    let naive = epoch + offsetMs(at: epoch)
    let days = naive.floorDivided(by: Self.dayMs)
    let msOfDay = Int(naive - days * Self.dayMs)
    let (year, month, day) = Self.civil(fromDays: days)
    let weekday = Int(((days + 4) % 7 + 7) % 7)
    return Fields(
      year: year, month: month - 1, day: day, hour: msOfDay / 3_600_000,
      minute: msOfDay / 60_000 % 60, second: msOfDay / 1000 % 60, millisecond: msOfDay % 1000,
      weekday: weekday)
  }

  /// `new Date(year, month, day, hour, minute, second, millisecond).getTime()`.
  func make(
    _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0,
    _ millisecond: Int = 0
  ) -> Int64 {
    let naive =
      Self.naiveDays(year, month, day) * Self.dayMs + Int64(hour) * 3_600_000
      + Int64(minute) * 60_000 + Int64(second) * 1000 + Int64(millisecond)
    return fromNaive(naive)
  }

  /// the local wall-clock fields of an instant read as if UTC (`Date.UTC` of them).
  func naive(_ epoch: Int64) -> Int64 {
    epoch + offsetMs(at: epoch)
  }

  /// `d.setDate(d.getDate() + days)` on a copy of `epoch`.
  func addDays(_ epoch: Int64, _ days: Int) -> Int64 {
    let local = fields(epoch)
    return make(
      local.year, local.month, local.day + days, local.hour, local.minute, local.second,
      local.millisecond)
  }

  /// the local midnight starting the day of `epoch` (`new Date(y, m, d)`).
  func dateOnly(_ epoch: Int64) -> Int64 {
    let local = fields(epoch)
    return make(local.year, local.month, local.day)
  }

  /// days in a month, `month` counted from 0 and allowed to overflow into other years.
  static func daysInMonth(_ year: Int, _ month: Int) -> Int {
    Int(naiveDays(year, month + 1, 1) - naiveDays(year, month, 1))
  }

  private func offsetMs(at epoch: Int64) -> Int64 {
    let date = Date(timeIntervalSince1970: TimeInterval(epoch) / 1000)
    return Int64(timeZone.secondsFromGMT(for: date)) * 1000
  }

  private func fromNaive(_ naive: Int64) -> Int64 {
    let before = offsetMs(at: naive - Self.dayMs)
    let after = offsetMs(at: naive + Self.dayMs)
    let fits = [before, after].filter { offset in offsetMs(at: naive - offset) == offset }
    if let earliest = fits.map({ offset in naive - offset }).min() {
      return earliest
    } else {
      return naive - before
    }
  }

  /// JavaScript's `MakeDay`: days since 1970-01-01 of a day, month counted from 0.
  private static func naiveDays(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
    let carried = Int64(month).floorDivided(by: 12)
    let monthInYear = Int(Int64(month) - carried * 12)
    return days(fromCivil: year + Int(carried), monthInYear + 1, 1) + Int64(day) - 1
  }

  private static func days(fromCivil year: Int, _ month: Int, _ day: Int) -> Int64 {
    let shiftedYear = Int64(month <= 2 ? year - 1 : year)
    let era = shiftedYear.floorDivided(by: 400)
    let yearOfEra = shiftedYear - era * 400
    let monthIndex = Int64(month > 2 ? month - 3 : month + 9)
    let dayOfYear = (153 * monthIndex + 2) / 5 + Int64(day) - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return era * 146_097 + dayOfEra - 719_468
  }

  private static func civil(fromDays days: Int64) -> (Int, Int, Int) {
    let shifted = days + 719_468
    let era = shifted.floorDivided(by: 146_097)
    let dayOfEra = shifted - era * 146_097
    let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let monthIndex = (5 * dayOfYear + 2) / 153
    let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
    let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
    let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    return (Int(year), Int(month), Int(day))
  }
}
