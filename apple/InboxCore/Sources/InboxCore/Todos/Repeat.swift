import Foundation

/// how often a repeating todo comes back.
public enum TodoRepeatUnit: String, Sendable, Hashable, Codable, CaseIterable {
  /// every N days.
  case day
  /// every N weeks, on a weekday.
  case week
  /// every N months, on a day of the month.
  case month
}

/// a repeating todo's rule, stored as the todo's `repeat`; times are local wall-clock, like
/// `snoozeUntil`.
public struct TodoRepeat: Sendable, Hashable, Codable {
  /// 1...7: every N days, weeks or months.
  public let every: Int
  /// what N counts.
  public let unit: TodoRepeatUnit
  /// ISO weekday (Monday = 1); used by `week`.
  public let weekday: Int
  /// 1...31, or ``TodoRepeatRules/lastDay``; used by `month`.
  public let monthDay: Int
  /// `HH:mm`.
  public let at: String
  /// `YYYY-MM-DD` the every-N count starts from: the first occurrence when the rule was saved.
  public let anchor: String

  /// make a rule from its fields.
  public init(
    every: Int, unit: TodoRepeatUnit, weekday: Int, monthDay: Int, at: String, anchor: String
  ) {
    self.every = every
    self.unit = unit
    self.weekday = weekday
    self.monthDay = monthDay
    self.at = at
    self.anchor = anchor
  }

  /// the rule as Firestore stores it.
  public var data: JSONValue {
    .object([
      "every": .number(Double(every)), "unit": .string(unit.rawValue),
      "weekday": .number(Double(weekday)), "monthDay": .number(Double(monthDay)),
      "at": .string(at), "anchor": .string(anchor),
    ])
  }
}

/// a rule as the editor makes it, before it has an anchor.
public struct TodoRepeatDraft: Sendable, Hashable, Codable {
  /// 1...7: every N days, weeks or months.
  public let every: Int
  /// what N counts.
  public let unit: TodoRepeatUnit
  /// ISO weekday (Monday = 1); used by `week`.
  public let weekday: Int
  /// 1...31, or ``TodoRepeatRules/lastDay``; used by `month`.
  public let monthDay: Int
  /// `HH:mm`.
  public let at: String

  /// make a draft from its fields.
  public init(every: Int, unit: TodoRepeatUnit, weekday: Int, monthDay: Int, at: String) {
    self.every = every
    self.unit = unit
    self.weekday = weekday
    self.monthDay = monthDay
    self.at = at
  }

  func anchored(_ anchor: String, every override: Int? = nil) -> TodoRepeat {
    TodoRepeat(
      every: override ?? every, unit: unit, weekday: weekday, monthDay: monthDay, at: at,
      anchor: anchor)
  }
}

/// latr's repeat rules (`shared/src/todos/repeat.ts`): reading, next occurrence, anchoring, text.
public enum TodoRepeatRules {
  /// ``TodoRepeat/monthDay`` for the last day of each month.
  public static let lastDay = -1

  private static let weekdayNames = [
    "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
  ]
  // longest gap between two occurrences is 7 months; a date search past this has gone wrong.
  private static let searchDays: Int64 = 400

  private static func wholeNumber(_ value: JSONValue?, in range: ClosedRange<Int>) -> Int? {
    guard let number = value?.doubleValue, number.rounded() == number,
      number >= Double(range.lowerBound), number <= Double(range.upperBound)
    else { return nil }
    return Int(number)
  }

  private static func digits(_ text: Substring) -> Int? {
    text.allSatisfy { character in character.isASCII && character.isNumber } ? Int(text) : nil
  }

  private static func isClock(_ value: String) -> Bool {
    let parts = value.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
      let hour = digits(parts[0]), let minute = digits(parts[1])
    else { return false }
    return hour < 24 && minute < 60
  }

  private static func ymd(_ date: String) -> (year: Int, month: Int, day: Int) {
    let units = Array(date.utf16)
    let number = { (start: Int, end: Int) in
      Int(SearchText.slice(units, start, end)) ?? 0
    }
    return (number(0, 4), number(5, 7), number(8, 10))
  }

  private static func isDate(_ value: String) -> Bool {
    let parts = value.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
      parts.allSatisfy({ part in digits(part) != nil })
    else { return false }
    let (year, month, day) = ymd(value)
    return month >= 1 && month <= 12 && day >= 1 && day <= daysInMonth(year, month)
  }

  /// a saved rule, or nil when it is missing or malformed.
  public static func readRepeat(_ value: JSONValue?) -> TodoRepeat? {
    guard let object = value?.objectValue,
      let every = wholeNumber(object["every"], in: 1...7),
      let unit = object["unit"]?.stringValue.flatMap(TodoRepeatUnit.init(rawValue:)),
      let weekday = wholeNumber(object["weekday"], in: 1...7),
      let monthDay = wholeNumber(object["monthDay"], in: lastDay...31), monthDay != 0,
      let at = object["at"]?.stringValue, isClock(at),
      let anchor = object["anchor"]?.stringValue, isDate(anchor)
    else { return nil }
    return TodoRepeat(
      every: every, unit: unit, weekday: weekday, monthDay: monthDay, at: at, anchor: anchor)
  }

  private static func daysInMonth(_ year: Int, _ month: Int) -> Int {
    if month == 2 {
      let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
      return leap ? 29 : 28
    } else {
      return [4, 6, 9, 11].contains(month) ? 30 : 31
    }
  }

  // days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's days_from_civil).
  private static func dayNumber(year: Int, month: Int, day: Int) -> Int64 {
    let shiftedYear = Int64(month <= 2 ? year - 1 : year)
    let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
    let yearOfEra = shiftedYear - era * 400
    let monthIndex = Int64(month > 2 ? month - 3 : month + 9)
    let dayOfYear = (153 * monthIndex + 2) / 5 + Int64(day) - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return era * 146_097 + dayOfEra - 719_468
  }

  private static func dayNumber(_ date: String) -> Int64 {
    let (year, month, day) = ymd(date)
    return dayNumber(year: year, month: month, day: day)
  }

  private static func civil(_ dayNum: Int64) -> (year: Int, month: Int, day: Int) {
    let shifted = dayNum + 719_468
    let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
    let dayOfEra = shifted - era * 146_097
    let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let monthIndex = (5 * dayOfYear + 2) / 153
    let day = Int(dayOfYear - (153 * monthIndex + 2) / 5 + 1)
    let month = Int(monthIndex < 10 ? monthIndex + 3 : monthIndex - 9)
    let year = Int(yearOfEra + era * 400) + (month <= 2 ? 1 : 0)
    return (year, month, day)
  }

  private static func fromDayNumber(_ dayNum: Int64) -> String {
    let (year, month, day) = civil(dayNum)
    return String(format: "%04d-%02d-%02d", year, month, day)
  }

  // ISO weekday of a day number; day 0 (1970-01-01) was a Thursday.
  private static func isoWeekday(_ dayNum: Int64) -> Int64 {
    mod(dayNum + 3, 7) + 1
  }

  private static func mod(_ value: Int64, _ divisor: Int64) -> Int64 {
    ((value % divisor) + divisor) % divisor
  }

  private static func matches(_ rule: TodoRepeat, _ dayNum: Int64) -> Bool {
    let anchorNum = dayNumber(rule.anchor)
    let every = Int64(rule.every)
    switch rule.unit {
    case .day:
      return mod(dayNum - anchorNum, every) == 0
    case .week:
      let monday = dayNum - (isoWeekday(dayNum) - 1)
      let anchorMonday = anchorNum - (isoWeekday(anchorNum) - 1)
      return isoWeekday(dayNum) == Int64(rule.weekday)
        && mod((monday - anchorMonday) / 7, every) == 0
    case .month:
      let (year, month, day) = civil(dayNum)
      let (anchorYear, anchorMonth, _) = ymd(rule.anchor)
      let length = daysInMonth(year, month)
      let target = rule.monthDay == lastDay ? length : min(rule.monthDay, length)
      let months = Int64(year * 12 + month - (anchorYear * 12 + anchorMonth))
      return day == target && mod(months, every) == 0
    }
  }

  /// the first occurrence strictly after `after`, both local `YYYY-MM-DDTHH:mm:ss`.
  public static func nextOccurrence(_ rule: TodoRepeat, after: String) -> String {
    let start = dayNumber(JavaScriptText.prefix(after, units: 10))
    for dayNum in start..<(start + searchDays) where matches(rule, dayNum) {
      let occurrence = "\(fromDayNumber(dayNum))T\(rule.at):00"
      if JavaScriptText.precedes(after, occurrence) { return occurrence }
    }
    preconditionFailure("no occurrence of \(rule) after \(after)")
  }

  /// the rule saved at `now` (local `YYYY-MM-DDTHH:mm:ss`), anchored on its first occurrence.
  public static func anchorRepeat(_ draft: TodoRepeatDraft, now: String) -> TodoRepeat {
    let first = nextOccurrence(
      draft.anchored(JavaScriptText.prefix(now, units: 10), every: 1), after: now)
    return draft.anchored(JavaScriptText.prefix(first, units: 10))
  }

  private static func ordinal(_ day: Int) -> String {
    let tens = day % 100
    if tens >= 11 && tens <= 13 {
      return "\(day)th"
    } else if day % 10 == 1 {
      return "\(day)st"
    } else if day % 10 == 2 {
      return "\(day)nd"
    } else if day % 10 == 3 {
      return "\(day)rd"
    } else {
      return "\(day)th"
    }
  }

  /// the repeating row's second line, such as "Repeats every Monday at 07:00".
  public static func repeatText(_ rule: TodoRepeat) -> String {
    let plural = rule.every > 1
    let when: String
    switch rule.unit {
    case .day:
      when = plural ? "every \(rule.every) days" : "every day"
    case .week:
      let name = weekdayNames[rule.weekday - 1]
      when = plural ? "every \(rule.every) weeks on \(name)" : "every \(name)"
    case .month:
      let day = rule.monthDay == lastDay ? "the last day" : "the \(ordinal(rule.monthDay))"
      when = plural ? "every \(rule.every) months on \(day)" : "every month on \(day)"
    }
    return "Repeats \(when) at \(rule.at)"
  }
}
