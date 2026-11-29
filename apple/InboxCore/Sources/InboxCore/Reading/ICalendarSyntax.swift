import Foundation

/// one content line of iCalendar text: a property with its parameters and raw value.
struct ICalProperty: Sendable, Hashable {
  /// property name, upper-case.
  let name: String
  /// parameter values by upper-case name; a parameter given twice keeps the first.
  let parameters: [String: String]
  /// the value as written, unescaped only by unfolding.
  let value: String

  /// a parameter's value, or nil.
  func parameter(_ name: String) -> String? {
    parameters[name.uppercased()]
  }
}

/// an iCalendar component (VCALENDAR, VEVENT, VTIMEZONE…) with its properties and children.
struct ICalComponent: Sendable, Hashable {
  /// component name, upper-case.
  let name: String
  /// its properties, in order.
  var properties: [ICalProperty] = []
  /// its child components, in order.
  var components: [ICalComponent] = []

  /// the first property of a name, or nil.
  func first(_ name: String) -> ICalProperty? {
    let wanted = name.uppercased()
    return properties.first { property in property.name == wanted }
  }

  /// every property of a name, in order.
  func all(_ name: String) -> [ICalProperty] {
    let wanted = name.uppercased()
    return properties.filter { property in property.name == wanted }
  }

  /// every child component of a name, in order.
  func children(_ name: String) -> [ICalComponent] {
    let wanted = name.uppercased()
    return components.filter { component in component.name == wanted }
  }
}

/// why iCalendar text couldn't be read.
struct ICalSyntaxError: Error, Sendable, Hashable {
  /// what was wrong.
  let reason: String
}

/// a wall-clock date and time as iCalendar writes it, with no zone.
struct ICalWallTime: Sendable, Hashable {
  /// year.
  let year: Int
  /// month, 1–12.
  let month: Int
  /// day of the month.
  let day: Int
  /// hour, 0–23.
  let hour: Int
  /// minute.
  let minute: Int
  /// second.
  let second: Int

  /// days from 1970-01-01 to a civil date (proleptic Gregorian).
  static func days(year: Int, month: Int, day: Int) -> Int {
    let shifted = month <= 2 ? year - 1 : year
    let era = (shifted >= 0 ? shifted : shifted - 399) / 400
    let yearOfEra = shifted - era * 400
    let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return era * 146097 + dayOfEra - 719468
  }

  /// the civil date a count of days from 1970-01-01 falls on.
  static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
    let shifted = days + 719468
    let era = (shifted >= 0 ? shifted : shifted - 146096) / 146097
    let dayOfEra = shifted - era * 146097
    let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let monthIndex = (5 * dayOfYear + 2) / 153
    let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
    let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
    return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
  }

  /// seconds from 1970-01-01T00:00:00 to this wall time, as if it were UTC.
  var seconds: Int64 {
    Int64(Self.days(year: year, month: month, day: day)) * 86400
      + Int64(hour * 3600 + minute * 60 + second)
  }

  /// the wall time a count of seconds from 1970-01-01T00:00:00 names.
  init(seconds: Int64) {
    let days = Int((Double(seconds) / 86400).rounded(.down))
    let rest = Int(seconds - Int64(days) * 86400)
    let date = Self.civil(days)
    self.init(
      year: date.year, month: date.month, day: date.day, hour: rest / 3600,
      minute: rest % 3600 / 60, second: rest % 60)
  }

  /// make a wall time from its fields.
  init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) {
    self.year = year
    self.month = month
    self.day = day
    self.hour = hour
    self.minute = minute
    self.second = second
  }
}

/// reading iCalendar's content lines (RFC 5545 3.1) and values.
enum ICalSyntax {
  /// read iCalendar text into its top-level components.
  static func parse(_ text: String) throws(ICalSyntaxError) -> [ICalComponent] {
    let unfolded = unfold(text)
    var stack: [ICalComponent] = []
    var roots: [ICalComponent] = []
    for line in unfolded.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
      if line.allSatisfy(\.isWhitespace) { continue }
      let property = try contentLine(String(line))
      if property.name == "BEGIN" {
        stack.append(ICalComponent(name: property.value.uppercased()))
      } else if property.name == "END" {
        guard let open = stack.popLast(), open.name == property.value.uppercased() else {
          throw ICalSyntaxError(reason: "END:\(property.value) closes nothing")
        }
        if stack.isEmpty {
          roots.append(open)
        } else {
          stack[stack.count - 1].components.append(open)
        }
      } else if stack.isEmpty {
        throw ICalSyntaxError(reason: "\(property.name) outside a component")
      } else {
        stack[stack.count - 1].properties.append(property)
      }
    }
    guard stack.isEmpty else { throw ICalSyntaxError(reason: "\(stack[0].name) never ends") }
    return roots
  }

  /// text with each line break that a space or tab follows taken out, with that space or tab.
  private static func unfold(_ text: String) -> String {
    let scalars = Array(text.unicodeScalars)
    var out = String.UnicodeScalarView()
    var index = 0
    while index < scalars.count {
      let scalar = scalars[index]
      if scalar == "\r" || scalar == "\n" {
        let breakEnd =
          scalar == "\r" && index + 1 < scalars.count && scalars[index + 1] == "\n"
          ? index + 2 : index + 1
        if breakEnd < scalars.count && (scalars[breakEnd] == " " || scalars[breakEnd] == "\t") {
          index = breakEnd + 1
          continue
        }
      }
      out.append(scalar)
      index += 1
    }
    return String(out)
  }

  /// a parameter value with RFC 6868's `^n`, `^'` and `^^` undone.
  private static func caretDecoded(_ value: String) -> String {
    guard value.contains("^") else { return value }
    var out = String.UnicodeScalarView()
    var caret = false
    for scalar in value.unicodeScalars {
      if caret {
        caret = false
        switch scalar {
        case "n", "N": out.append("\n")
        case "'": out.append("\"")
        case "^": out.append("^")
        default:
          out.append("^")
          out.append(scalar)
        }
      } else if scalar == "^" {
        caret = true
      } else {
        out.append(scalar)
      }
    }
    if caret { out.append("^") }
    return String(out)
  }

  /// one unfolded content line: `NAME;PARAM=value;…:value`.
  private static func contentLine(_ line: String) throws(ICalSyntaxError) -> ICalProperty {
    let scalars = Array(line.unicodeScalars)
    var index = 0
    func readUntil(_ stops: Set<Unicode.Scalar>) -> String {
      let start = index
      while index < scalars.count && !stops.contains(scalars[index]) { index += 1 }
      return String(String.UnicodeScalarView(scalars[start..<index]))
    }
    let name = readUntil([";", ":"]).uppercased()
    guard !name.isEmpty, index < scalars.count else {
      throw ICalSyntaxError(reason: "no value in \(line)")
    }
    var parameters: [String: String] = [:]
    while index < scalars.count && scalars[index] == ";" {
      index += 1
      let key = readUntil(["=", ";", ":"]).uppercased()
      var value = ""
      if index < scalars.count && scalars[index] == "=" {
        index += 1
        var pieces: [String] = []
        repeat {
          if index < scalars.count && scalars[index] == "," { index += 1 }
          if index < scalars.count && scalars[index] == "\"" {
            index += 1
            pieces.append(readUntil(["\""]))
            if index < scalars.count { index += 1 }
          } else {
            pieces.append(readUntil([",", ";", ":"]))
          }
        } while index < scalars.count && scalars[index] == ","
        value = pieces.first ?? ""
      }
      if parameters[key] == nil { parameters[key] = caretDecoded(value) }
    }
    guard index < scalars.count, scalars[index] == ":" else {
      throw ICalSyntaxError(reason: "no value in \(line)")
    }
    let value = String(String.UnicodeScalarView(scalars[(index + 1)...]))
    return ICalProperty(name: name, parameters: parameters, value: value)
  }

  /// a TEXT value with its backslash escapes undone.
  static func unescapedText(_ value: String) -> String {
    var out = String.UnicodeScalarView()
    var escaped = false
    for scalar in value.unicodeScalars {
      if escaped {
        escaped = false
        out.append(scalar == "n" || scalar == "N" ? "\n" : scalar)
      } else if scalar == "\\" {
        escaped = true
      } else {
        out.append(scalar)
      }
    }
    if escaped { out.append("\\") }
    return String(out)
  }

  /// a DATE (`yyyymmdd`) or DATE-TIME (`yyyymmddThhmmss`, maybe ending in `Z`) value: its wall
  /// time, whether it is a date, and whether it is UTC.
  static func time(_ value: String) -> (wall: ICalWallTime, isDate: Bool, isUtc: Bool)? {
    let trimmed = JavaScriptText.trim(value)
    if let match = trimmed.wholeMatch(of: /([0-9]{4})([0-9]{2})([0-9]{2})/),
      let year = Int(match.1), let month = Int(match.2), let day = Int(match.3)
    {
      return (ICalWallTime(year: year, month: month, day: day), true, false)
    } else if let match = trimmed.wholeMatch(
      of: /([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})(Z?)/),
      let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
      let hour = Int(match.4), let minute = Int(match.5), let second = Int(match.6)
    {
      let wall = ICalWallTime(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second)
      return (wall, false, !match.7.isEmpty)
    } else {
      return nil
    }
  }

  /// a DURATION value (`P1D`, `-PT15M`, `P2W`) in seconds, or nil (also when it is too long to
  /// count).
  static func duration(_ value: String) -> Int64? {
    let pattern =
      /([+-])?P(?:([0-9]+)W)?(?:([0-9]+)D)?(?:T(?:([0-9]+)H)?(?:([0-9]+)M)?(?:([0-9]+)S)?)?/
    guard let match = JavaScriptText.trim(value).wholeMatch(of: pattern) else { return nil }
    var total: Int64 = 0
    for (text, unit) in [
      (match.2, 604800), (match.3, 86400), (match.4, 3600), (match.5, 60), (match.6, 1),
    ] as [(Substring?, Int64)] {
      guard let text else { continue }
      guard let count = Int64(text) else { return nil }
      let (part, multiplyOverflow) = count.multipliedReportingOverflow(by: unit)
      let (sum, addOverflow) = total.addingReportingOverflow(part)
      guard !multiplyOverflow, !addOverflow else { return nil }
      total = sum
    }
    return match.1 == "-" ? -total : total
  }

  /// a UTC offset value (`-0500`, `+053000`) in seconds, or nil.
  static func utcOffset(_ value: String) -> Int64? {
    guard
      let match = JavaScriptText.trim(value).wholeMatch(
        of: /([+-])([0-9]{2})([0-9]{2})([0-9]{2})?/),
      let hours = Int64(match.2), let minutes = Int64(match.3)
    else { return nil }
    let seconds = hours * 3600 + minutes * 60 + (match.4.flatMap { part in Int64(part) } ?? 0)
    return match.1 == "-" ? -seconds : seconds
  }

  /// an RRULE value's parts, names upper-case.
  static func ruleParts(_ value: String) -> [String: String] {
    var parts: [String: String] = [:]
    for pair in value.split(separator: ";") {
      guard let equals = pair.firstIndex(of: "="), equals > pair.startIndex else { continue }
      parts[pair[..<equals].uppercased()] = String(pair[pair.index(after: equals)...])
    }
    return parts
  }
}

/// a VTIMEZONE: the offsets its observances set, from their onsets on.
struct ICalZone: Sendable, Hashable {
  /// one STANDARD or DAYLIGHT observance.
  struct Observance: Sendable, Hashable {
    /// its first onset, in the wall time before it.
    let start: ICalWallTime
    /// the offset before each onset, in seconds.
    let offsetFrom: Int64
    /// the offset from each onset on, in seconds.
    let offsetTo: Int64
    /// its yearly rule's parts, or nil when it has none (or one that isn't yearly).
    let yearlyRule: [String: String]?
    /// further onsets it lists by RDATE.
    let extraOnsets: [ICalWallTime]
  }

  /// the zone's `TZID`.
  let tzid: String
  /// its observances.
  let observances: [Observance]

  /// read a VTIMEZONE; a rule that isn't FREQ=YEARLY is dropped, so the observance applies from
  /// its DTSTART on.
  init?(_ component: ICalComponent) {
    guard let tzid = component.first("TZID")?.value else { return nil }
    self.tzid = tzid
    observances = component.components.compactMap { observance in
      guard observance.name == "STANDARD" || observance.name == "DAYLIGHT",
        let start = observance.first("DTSTART").flatMap({ property in
          ICalSyntax.time(property.value)
        }),
        let to = observance.first("TZOFFSETTO").flatMap({ property in
          ICalSyntax.utcOffset(property.value)
        })
      else { return nil }
      let from = observance.first("TZOFFSETFROM").flatMap { property in
        ICalSyntax.utcOffset(property.value)
      }
      let rule = observance.first("RRULE").map { property in ICalSyntax.ruleParts(property.value) }
      let extra = observance.all("RDATE").flatMap { property in
        property.value.split(separator: ",").compactMap { value in
          ICalSyntax.time(String(value))?.wall
        }
      }
      return Observance(
        start: start.wall, offsetFrom: from ?? to, offsetTo: to,
        yearlyRule: rule?["FREQ"]?.uppercased() == "YEARLY" ? rule : nil, extraOnsets: extra)
    }
  }

  private static let weekdays = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

  /// the onset a yearly rule gives in a year, or nil when it gives none there.
  private static func yearlyOnset(_ observance: Observance, _ rule: [String: String], year: Int)
    -> ICalWallTime?
  {
    let start = observance.start
    guard year >= start.year else { return nil }
    let interval = max(1, Int(rule["INTERVAL"] ?? "1") ?? 1)
    guard (year - start.year) % interval == 0 else { return nil }
    if let count = rule["COUNT"].flatMap({ text in Int(text) }),
      (year - start.year) / interval >= count
    {
      return nil
    }
    let month =
      rule["BYMONTH"].flatMap { text in
        text.split(separator: ",").first.flatMap { first in Int(first) }
      }
      ?? start.month
    var day = start.day
    if let byDay = rule["BYDAY"]?.uppercased(),
      let match = byDay.split(separator: ",").first?.wholeMatch(
        of: /([+-]?[0-9]+)?(SU|MO|TU|WE|TH|FR|SA)/)
    {
      let position = match.1.flatMap { text in Int(text) } ?? 1
      guard (-5...5).contains(position) else { return nil }
      let weekday = weekdays.firstIndex(of: String(match.2)) ?? 0
      let monthLength =
        ICalWallTime.days(year: month == 12 ? year + 1 : year, month: month % 12 + 1, day: 1)
        - ICalWallTime.days(year: year, month: month, day: 1)
      let firstWeekday = (ICalWallTime.days(year: year, month: month, day: 1) % 7 + 11) % 7
      let firstMatch = (weekday - firstWeekday + 7) % 7 + 1
      if position > 0 {
        day = firstMatch + (position - 1) * 7
      } else {
        let lastMatch = firstMatch + (monthLength - firstMatch) / 7 * 7
        day = lastMatch + (position + 1) * 7
      }
      guard day >= 1 && day <= monthLength else { return nil }
    } else if let monthDay = rule["BYMONTHDAY"].flatMap({ text in Int(text) }) {
      day = monthDay
    }
    let onset = ICalWallTime(
      year: year, month: month, day: day, hour: start.hour, minute: start.minute,
      second: start.second)
    if let until = rule["UNTIL"].flatMap(ICalSyntax.time) {
      let onsetUtc = onset.seconds - observance.offsetFrom
      let untilSeconds =
        until.isUtc ? until.wall.seconds : until.wall.seconds - observance.offsetFrom
      if onsetUtc > untilSeconds { return nil }
    }
    return onset.seconds < start.seconds ? nil : onset
  }

  /// the zone's offset from UTC, in seconds, at a wall time: the one the latest onset at or
  /// before it sets, else the earliest observance's offset before it.
  func offset(at wall: ICalWallTime) -> Int64 {
    let target = wall.seconds
    var best: (onset: Int64, offset: Int64)?
    var earliest: (onset: Int64, offset: Int64)?
    for observance in observances {
      var onsets = [observance.start] + observance.extraOnsets
      if let rule = observance.yearlyRule {
        for year in (wall.year - 1)...(wall.year + 1) {
          if let onset = Self.yearlyOnset(observance, rule, year: year) { onsets.append(onset) }
        }
      }
      for onset in onsets {
        let seconds = onset.seconds
        if seconds <= target, best.map({ found in seconds >= found.onset }) ?? true {
          best = (seconds, observance.offsetTo)
        }
        if earliest.map({ found in seconds < found.onset }) ?? true {
          earliest = (seconds, observance.offsetFrom)
        }
      }
    }
    return best?.offset ?? earliest?.offset ?? 0
  }
}
