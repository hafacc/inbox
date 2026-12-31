import Foundation

/// when an event starts or ends: a whole day (all-day events), or an instant.
public enum EventTime: Sendable, Hashable, Codable {
  /// a whole day, `yyyy-mm-dd`; an all-day end is the day after the last day.
  case date(String)
  /// an instant: ISO 8601 in UTC (`2026-11-10T17:00:00Z`), and the IANA zone it was written in
  /// (`UTC` for `Z` times), or nil when unknown or floating.
  case dateTime(utc: String, timeZone: String?)

  private enum CodingKeys: String, CodingKey {
    case kind, date, utc, timeZone
  }

  /// when it starts, as epoch ms: the instant, or a whole day's first instant in `zone`.
  public func epochStart(zone: TimeZone = .current) -> Int64? {
    switch self {
    case .dateTime(let utc, _):
      return ISO8601DateFormatter().date(from: utc).map { date in
        Int64((date.timeIntervalSince1970 * 1000).rounded())
      }
    case .date(let ymd):
      // as `new Date(y, m, d)`: a midnight the clock skips moves forward to the first instant.
      guard let match = ymd.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
        let year = Int(match.1), let month = Int(match.2), let day = Int(match.3)
      else { return nil }
      return WallClock(timeZone: zone).make(year, month - 1, day)
    }
  }

  /// read the shared JSON form: `{ kind: "date", date }` or `{ kind: "dateTime", utc, timeZone }`.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if try container.decode(String.self, forKey: .kind) == "date" {
      self = .date(try container.decode(String.self, forKey: .date))
    } else {
      self = .dateTime(
        utc: try container.decode(String.self, forKey: .utc),
        timeZone: try container.decodeIfPresent(String.self, forKey: .timeZone))
    }
  }

  /// write the shared JSON form.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .date(let date):
      try container.encode("date", forKey: .kind)
      try container.encode(date, forKey: .date)
    case .dateTime(let utc, let timeZone):
      try container.encode("dateTime", forKey: .kind)
      try container.encode(utc, forKey: .utc)
      try container.encode(timeZone, forKey: .timeZone)
    }
  }
}

/// someone named in an invite.
public struct CalendarPerson: Sendable, Hashable, Codable {
  /// address, without `mailto:`.
  public let email: String
  /// `CN`, or empty when missing or just the address.
  public let name: String

  /// make a person from an address and a name.
  public init(email: String, name: String) {
    self.email = email
    self.name = name
  }
}

/// an invited person, room or group.
public struct Attendee: Sendable, Hashable, Codable {
  /// address, without `mailto:`.
  public let email: String
  /// `CN`, or empty when missing or just the address.
  public let name: String
  /// `PARTSTAT`: NEEDS-ACTION (default), ACCEPTED, DECLINED, TENTATIVE, DELEGATED and others.
  public let partstat: String
  /// `ROLE`: REQ-PARTICIPANT (default), OPT-PARTICIPANT, CHAIR, NON-PARTICIPANT.
  public let role: String
  /// `CUTYPE`: INDIVIDUAL (default), ROOM, RESOURCE, GROUP and others.
  public let kind: String
  /// `RSVP=TRUE`: a reply is asked for.
  public let rsvp: Bool

  /// the attendee as a person.
  public var person: CalendarPerson {
    CalendarPerson(email: email, name: name)
  }
}

/// one VEVENT.
public struct CalendarEvent: Sendable, Hashable, Codable {
  /// `UID`.
  public let uid: String
  /// `SEQUENCE`, 0 when missing.
  public let sequence: Int
  /// the occurrence a changed instance replaces, or nil for the event itself.
  public let recurrenceId: EventTime?
  /// `STATUS` (CONFIRMED, TENTATIVE, CANCELLED), or nil.
  public let status: String?
  /// `SUMMARY`, the title; empty when missing.
  public let summary: String
  /// `LOCATION`; empty when missing.
  public let location: String
  /// `DESCRIPTION`; empty when missing.
  public let description: String
  /// nil when missing, or when neither its EMAIL nor its value is a plain address.
  public let organizer: CalendarPerson?
  /// those with a plain address (EMAIL, else the value), in order.
  public let attendees: [Attendee]
  /// from DTSTART.
  public let start: EventTime
  /// from DTEND, else DTSTART + DURATION, else the next day (all-day) or the start.
  public let end: EventTime
  /// the repeat rule in English (`Weekly on Tuesday`), or nil when it doesn't repeat.
  public let recurrence: String?
}

/// a text/calendar part.
public struct CalendarInvite: Sendable, Hashable, Codable {
  /// `METHOD` upper-case (REQUEST, CANCEL, REPLY, PUBLISH…), or nil.
  public let method: String?
  /// its events, in order.
  public let events: [CalendarEvent]
}

/// an RSVP answer.
public enum ReplyPartstat: String, Sendable, Hashable, Codable, CaseIterable {
  /// going.
  case accepted = "ACCEPTED"
  /// maybe.
  case tentative = "TENTATIVE"
  /// not going.
  case declined = "DECLINED"
}

/// what an RSVP by mail needs.
public struct ReplyInput: Sendable, Hashable {
  /// the event answered (an occurrence when it has a RECURRENCE-ID).
  public let event: CalendarEvent
  /// the user, as invited (``ICalendar/findAttendee(_:ownAddresses:)``) or their own address.
  public let attendee: CalendarPerson
  /// the answer.
  public let partstat: ReplyPartstat
  /// epoch ms, for DTSTAMP.
  public let now: Int64
  /// a note to the organizer, or nil.
  public let comment: String?

  /// make a reply's input from its parts.
  public init(
    event: CalendarEvent, attendee: CalendarPerson, partstat: ReplyPartstat, now: Int64,
    comment: String?
  ) {
    self.event = event
    self.attendee = attendee
    self.partstat = partstat
    self.now = now
    self.comment = comment
  }
}

/// the mail an RSVP goes in, besides the calendar part.
public struct ReplyMail: Sendable, Hashable, Codable {
  /// the organizer.
  public let to: Mailbox
  /// `Accepted: Design review`.
  public let subject: String
  /// body, markdown: `Maya Chen has accepted this invitation.` and the comment.
  public let markdown: String
}

/// an invite with no organizer, so no reply can be sent.
public struct MissingOrganizerError: Error, Sendable, Hashable, CustomStringConvertible {
  /// the error's message.
  public var description: String { "The invite has no organizer" }
}

/// calendar invites: text/calendar (iCalendar, RFC 5545) read into a card, and the iTIP REPLY
/// (RFC 5546) an RSVP by mail sends (`shared/src/calendar.ts`).
public enum ICalendar {
  /// `PRODID` written into replies.
  public static let prodid = "-//hafa.cc//Inbox//EN"

  /// windows zone names (Outlook's TZIDs) for the zones most invites use.
  public static let windowsZones: [String: String] = [
    "Eastern Standard Time": "America/New_York",
    "Central Standard Time": "America/Chicago",
    "Mountain Standard Time": "America/Denver",
    "US Mountain Standard Time": "America/Phoenix",
    "Pacific Standard Time": "America/Los_Angeles",
    "Alaskan Standard Time": "America/Anchorage",
    "Hawaiian Standard Time": "Pacific/Honolulu",
    "Atlantic Standard Time": "America/Halifax",
    "GMT Standard Time": "Europe/London",
    "Greenwich Standard Time": "Atlantic/Reykjavik",
    "W. Europe Standard Time": "Europe/Berlin",
    "Romance Standard Time": "Europe/Paris",
    "Central Europe Standard Time": "Europe/Budapest",
    "Central European Standard Time": "Europe/Warsaw",
    "FLE Standard Time": "Europe/Kyiv",
    "India Standard Time": "Asia/Kolkata",
    "China Standard Time": "Asia/Shanghai",
    "Singapore Standard Time": "Asia/Singapore",
    "Tokyo Standard Time": "Asia/Tokyo",
    "AUS Eastern Standard Time": "Australia/Sydney",
    "UTC": "UTC",
  ]

  private static let crlf = "\r\n"
  private static let dayMilliseconds: Int64 = 24 * 60 * 60 * 1000

  private static func isIanaZone(_ name: String) -> Bool {
    (name == "UTC" || name.wholeMatch(of: /[A-Za-z_]+(\/[A-Za-z0-9_+-]+)+/) != nil)
      && TimeZone(identifier: name) != nil
  }

  /// the IANA zone a `TZID` names (itself, or a Windows name), or nil.
  public static func ianaZone(_ tzid: String) -> String? {
    let trimmed = JavaScriptText.trim(tzid)
    return isIanaZone(trimmed) ? trimmed : windowsZones[trimmed]
  }

  /// offset of a zone from UTC at an instant, in ms.
  private static func zoneOffset(_ epochMs: Int64, _ zone: TimeZone) -> Int64 {
    let seconds = (Double(epochMs) / 1000).rounded(.down)
    return Int64(zone.secondsFromGMT(for: Date(timeIntervalSince1970: seconds))) * 1000
  }

  /// a wall-clock time in a zone as epoch ms, as java.time's `ZonedDateTime.of` does: a time the
  /// clock repeats takes the earlier instant, one it skips moves forward by the gap.
  private static func wallToEpoch(_ time: ICalWallTime, _ zone: TimeZone) -> Int64 {
    let wall = time.seconds * 1000
    let before = zoneOffset(wall - dayMilliseconds, zone)
    let after = zoneOffset(wall + dayMilliseconds, zone)
    let valid = [wall - before, wall - after].filter { epoch in
      zoneOffset(epoch, zone) == wall - epoch
    }
    return valid.min() ?? wall - before
  }

  private static func isoUtc(_ epochMs: Int64) -> String {
    let wall = ICalWallTime(seconds: Int64((Double(epochMs) / 1000).rounded(.down)))
    return "\(Format.zeroPad(wall.year, width: 4))-\(Format.zeroPad(wall.month))-"
      + "\(Format.zeroPad(wall.day))T\(Format.zeroPad(wall.hour)):\(Format.zeroPad(wall.minute)):"
      + "\(Format.zeroPad(wall.second))Z"
  }

  /// the zone a time is read in, as the part gives it.
  private enum WrittenZone {
    case utc
    case vtimezone(ICalZone)
    case none
  }

  /// a time value with how it was written.
  private struct WrittenTime {
    let wall: ICalWallTime
    let isDate: Bool
    let zone: WrittenZone
  }

  /// the part's VTIMEZONEs, by TZID.
  private struct Zones {
    let byId: [String: ICalZone]
  }

  private static func writtenTime(_ property: ICalProperty, _ zones: Zones) -> WrittenTime? {
    guard let parsed = ICalSyntax.time(property.value) else { return nil }
    let zone: WrittenZone
    if parsed.isUtc {
      zone = .utc
    } else if let tzid = property.parameter("TZID") {
      if let found = zones.byId[tzid] {
        zone = .vtimezone(found)
      } else if ["UTC", "Z", "GMT"].contains(tzid) {
        zone = .utc
      } else {
        zone = .none
      }
    } else {
      zone = .none
    }
    return WrittenTime(wall: parsed.wall, isDate: parsed.isDate, zone: zone)
  }

  /// a time with the TZID it was written with, resolved to an ``EventTime``.
  private static func eventTime(_ time: WrittenTime, _ tzid: String?, _ defaultTimeZone: TimeZone)
    -> EventTime
  {
    let wall = time.wall
    if time.isDate {
      return .date(
        "\(Format.zeroPad(wall.year, width: 4))-\(Format.zeroPad(wall.month))-"
          + Format.zeroPad(wall.day))
    }
    let named = tzid.flatMap(ianaZone)
    switch time.zone {
    case .utc:
      return .dateTime(utc: isoUtc(wall.seconds * 1000), timeZone: "UTC")
    case .vtimezone(let zone) where tzid != nil && zone.tzid == tzid:
      // resolved from the part's own VTIMEZONE.
      let epoch = (wall.seconds - zone.offset(at: wall)) * 1000
      return .dateTime(utc: isoUtc(epoch), timeZone: named)
    default:
      let zone = named.flatMap { name in TimeZone(identifier: name) } ?? defaultTimeZone
      return .dateTime(utc: isoUtc(wallToEpoch(wall, zone)), timeZone: named)
    }
  }

  private static func propertyTime(
    _ component: ICalComponent, _ name: String, _ zones: Zones, _ defaultTimeZone: TimeZone
  ) -> EventTime? {
    if let property = component.first(name), let time = writtenTime(property, zones) {
      return eventTime(time, property.parameter("TZID"), defaultTimeZone)
    } else {
      return nil
    }
  }

  private static func text(_ component: ICalComponent, _ name: String) -> String {
    component.first(name).map { property in
      JavaScriptText.trim(ICalSyntax.unescapedText(property.value))
    } ?? ""
  }

  /// the person a property names, or nil when neither its EMAIL nor its value is a plain address.
  private static func person(_ property: ICalProperty) -> CalendarPerson? {
    let value = JavaScriptText.trim(property.value)
    let bare = value.lowercased().hasPrefix("mailto:") ? String(value.dropFirst(7)) : value
    guard
      let email = [property.parameter("EMAIL") ?? "", bare].map(JavaScriptText.trim)
        .first(where: PlainAddress.isPlainAddress)
    else { return nil }
    let cn = JavaScriptText.trim(property.parameter("CN") ?? "")
    return CalendarPerson(
      email: email, name: PlainAddress.addressKey(cn) == PlainAddress.addressKey(email) ? "" : cn)
  }

  private static func attendee(_ property: ICalProperty) -> Attendee? {
    guard let who = person(property) else { return nil }
    func upper(_ name: String, _ fallback: String) -> String {
      (property.parameter(name) ?? fallback).uppercased()
    }
    return Attendee(
      email: who.email, name: who.name, partstat: upper("PARTSTAT", "NEEDS-ACTION"),
      role: upper("ROLE", "REQ-PARTICIPANT"), kind: upper("CUTYPE", "INDIVIDUAL"),
      rsvp: upper("RSVP", "FALSE") == "TRUE")
  }

  /// seconds from 1970 to 0001-01-01 and to 10000-01-01: the years iCalendar can write.
  private static let firstWallSeconds: Int64 = -62_135_596_800
  private static let afterLastWallSeconds: Int64 = 253_402_300_800

  /// whether a VTIMEZONE rule has a BYMONTH item that isn't a month (1 to 12) or a BYDAY item
  /// that isn't a weekday with an optional position (1 to 53): ical.js refuses the whole part then.
  private static func hasUnreadableZoneRule(_ root: ICalComponent) -> Bool {
    root.children("VTIMEZONE").contains { zone in
      zone.components.contains { observance in
        observance.all("RRULE").contains { property in
          ICalSyntax.ruleParts(property.value).contains { name, value in
            let items = value.split(separator: ",", omittingEmptySubsequences: false)
            switch name {
            case "BYMONTH":
              return items.contains { item in
                item.wholeMatch(of: /\+?[0-9]+/) == nil || !(1...12).contains(Int(item) ?? 0)
              }
            case "BYDAY":
              return items.contains { item in
                item.wholeMatch(of: /[+-]?(?:5[0-3]|[1-4][0-9]|[1-9])?(?:SU|MO|TU|WE|TH|FR|SA)/)
                  == nil
              }
            default:
              return false
            }
          }
        }
      }
    }
  }

  private static func eventFrom(
    _ component: ICalComponent, _ zones: Zones, _ defaultTimeZone: TimeZone
  ) -> CalendarEvent? {
    guard let startProperty = component.first("DTSTART"),
      let startTime = writtenTime(startProperty, zones)
    else { return nil }
    let startTzid = startProperty.parameter("TZID")
    let start = eventTime(startTime, startTzid, defaultTimeZone)
    var end = propertyTime(component, "DTEND", zones, defaultTimeZone)
    if end == nil {
      var seconds = startTime.wall.seconds
      if let durationProperty = component.first("DURATION") {
        // ical.js walks a far end a month at a time, never finishing, so such an event is unread.
        guard let duration = ICalSyntax.duration(durationProperty.value),
          case (let sum, false) = seconds.addingReportingOverflow(duration),
          (firstWallSeconds..<afterLastWallSeconds).contains(sum)
        else { return nil }
        seconds = sum
      } else if startTime.isDate {
        seconds += 86400
      }
      let endTime = WrittenTime(
        wall: ICalWallTime(seconds: seconds), isDate: startTime.isDate, zone: startTime.zone)
      end = eventTime(endTime, startTzid, defaultTimeZone)
    }
    let sequenceText = component.first("SEQUENCE").map { property in
      JavaScriptText.trim(property.value)
    }
    let sequence =
      sequenceText.flatMap { text in
        text.prefixMatch(of: /[+-]?[0-9]+/).flatMap { match in Int(match.0) }
      } ?? 0
    let status = text(component, "STATUS").uppercased()
    let zone: TimeZone =
      if case .dateTime(_, let timeZone?) = start {
        TimeZone(identifier: timeZone) ?? defaultTimeZone
      } else {
        defaultTimeZone
      }
    return CalendarEvent(
      uid: text(component, "UID"), sequence: sequence,
      recurrenceId: propertyTime(component, "RECURRENCE-ID", zones, defaultTimeZone),
      status: status.isEmpty ? nil : status, summary: text(component, "SUMMARY"),
      location: text(component, "LOCATION"), description: text(component, "DESCRIPTION"),
      organizer: component.first("ORGANIZER").flatMap(person),
      attendees: component.all("ATTENDEE").compactMap(attendee), start: start, end: end ?? start,
      recurrence: component.first("RRULE").map { property in
        recurrenceText(property.value, timeZone: zone)
      })
  }

  /// read a text/calendar part.
  ///
  /// Times written with a `TZID` use the part's VTIMEZONE when it has one (Google, Outlook and
  /// Apple all send them), else the IANA zone the TZID names (or its Windows name), else
  /// `defaultTimeZone`; floating times use `defaultTimeZone`. A VTIMEZONE rule that isn't
  /// FREQ=YEARLY is ignored, and an event that can't be read is skipped. Nil when the text isn't
  /// iCalendar or holds no VEVENT with a DTSTART.
  ///
  /// ```swift
  /// let text = Mime.decodeBase64UrlText(part.data ?? "", charset: part.charset)
  /// if let invite = ICalendar.parseCalendar(text) { show(ICalendar.primaryEvent(invite)) }
  /// ```
  public static func parseCalendar(_ text: String, defaultTimeZone: TimeZone = .current)
    -> CalendarInvite?
  {
    guard let roots = try? ICalSyntax.parse(text), let root = roots.first,
      root.name == "VCALENDAR", !hasUnreadableZoneRule(root)
    else { return nil }
    var byId: [String: ICalZone] = [:]
    for component in root.children("VTIMEZONE") {
      if let zone = ICalZone(component), byId[zone.tzid] == nil { byId[zone.tzid] = zone }
    }
    let zones = Zones(byId: byId)
    let events = root.children("VEVENT").compactMap { component in
      eventFrom(component, zones, defaultTimeZone)
    }
    if !events.isEmpty {
      let method = root.first("METHOD").map { property in
        JavaScriptText.trim(ICalSyntax.unescapedText(property.value)).uppercased()
      }
      return CalendarInvite(method: method, events: events)
    } else {
      return nil
    }
  }

  /// the event a card shows: the first without a RECURRENCE-ID, else the first.
  public static func primaryEvent(_ invite: CalendarInvite) -> CalendarEvent? {
    invite.events.first { event in event.recurrenceId == nil } ?? invite.events.first
  }

  /// the attendee entry that is the user: the first whose address is one of `ownAddresses`.
  public static func findAttendee(_ event: CalendarEvent, ownAddresses: [String]) -> Attendee? {
    let own = Set(ownAddresses.map(PlainAddress.addressKey))
    return event.attendees.first { candidate in
      own.contains(PlainAddress.addressKey(candidate.email))
    }
  }

  private static let dayNames: [String: String] = [
    "MO": "Monday", "TU": "Tuesday", "WE": "Wednesday", "TH": "Thursday", "FR": "Friday",
    "SA": "Saturday", "SU": "Sunday",
  ]

  private static let ordinals: [String: String] = [
    "1": "first", "2": "second", "3": "third", "4": "fourth", "5": "fifth", "-1": "last",
  ]

  private static func englishList(_ items: [String]) -> String {
    if items.count <= 1 {
      items.first ?? ""
    } else {
      "\(items.dropLast().joined(separator: ", ")) and \(items[items.count - 1])"
    }
  }

  // the days in `month` (1–12) of `year`, proleptic Gregorian.
  private static func daysInMonth(_ year: Int, _ month: Int) -> Int {
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
    return month == 2 ? (leap ? 29 : 28) : [4, 6, 9, 11].contains(month) ? 30 : 31
  }

  /// `UNTIL` as `Dec 18, 2026`, the date in `timeZone` for a UTC time; nil when its day isn't in
  /// its month or its time isn't on a 24-hour clock.
  private static func untilText(_ until: String, _ timeZone: TimeZone) -> String? {
    guard
      let match = until.wholeMatch(
        of: /([0-9]{4})([0-9]{2})([0-9]{2})(?:T([0-9]{2})([0-9]{2})([0-9]{2})(Z?))?/),
      let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
      (1...12).contains(month), day >= 1, day <= daysInMonth(year, month)
    else { return nil }
    if let hourText = match.4, let minuteText = match.5, let secondText = match.6,
      (Int(hourText) ?? 99) > 23 || (Int(minuteText) ?? 99) > 59 || (Int(secondText) ?? 99) > 59
    {
      return nil
    }
    var date = ICalWallTime(year: year, month: month, day: day)
    if let hourText = match.4, let minuteText = match.5, let secondText = match.6,
      match.7 == "Z", let hour = Int(hourText), let minute = Int(minuteText),
      let second = Int(secondText)
    {
      let wall = ICalWallTime(
        year: date.year, month: date.month, day: date.day, hour: hour, minute: minute,
        second: second)
      let epoch = wall.seconds * 1000
      date = ICalWallTime(seconds: (epoch + zoneOffset(epoch, timeZone)) / 1000)
    }
    return "\(Format.monthAbbreviations[date.month - 1]) \(date.day), \(date.year)"
  }

  private static func whenFormatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = format
    return formatter
  }

  /// when an event happens, 24-hour, its instants in `timeZone`.
  ///
  /// `Thu, Nov 5 · 10:00–10:30`, `Thu, Nov 5 22:00 – Fri, Nov 6 01:00`, `Thu, Nov 5 · All day`
  /// or `Thu, Nov 5 – Sat, Nov 7`; empty when a time can't be read.
  public static func eventWhenText(
    start: EventTime, end: EventTime, timeZone: TimeZone = .current
  ) -> String {
    switch start {
    case .date(let first):
      let utc = TimeZone(identifier: "UTC")!
      let day = whenFormatter("EEE, MMM d", utc)
      if let firstDay = whenFormatter("yyyy-MM-dd", utc).date(from: first) {
        var lastDay = firstDay
        if case .date(let endText) = end,
          let endDay = whenFormatter("yyyy-MM-dd", utc).date(from: endText)
        {
          lastDay = endDay.addingTimeInterval(-86_400)
        }
        return lastDay > firstDay
          ? "\(day.string(from: firstDay)) – \(day.string(from: lastDay))"
          : "\(day.string(from: firstDay)) · All day"
      } else {
        return ""
      }
    case .dateTime(let startUtc, _):
      let day = whenFormatter("EEE, MMM d", timeZone)
      let clock = whenFormatter("HH:mm", timeZone)
      let ymd = whenFormatter("yyyy-MM-dd", timeZone)
      guard let from = ISO8601DateFormatter().date(from: startUtc) else { return "" }
      switch end {
      case .date:
        return "\(day.string(from: from)) · \(clock.string(from: from))"
      case .dateTime(let endUtc, _):
        if let to = ISO8601DateFormatter().date(from: endUtc) {
          return ymd.string(from: from) == ymd.string(from: to)
            ? "\(day.string(from: from)) · \(clock.string(from: from))–\(clock.string(from: to))"
            : "\(day.string(from: from)) \(clock.string(from: from)) – "
              + "\(day.string(from: to)) \(clock.string(from: to))"
        } else {
          return ""
        }
      }
    }
  }

  /// an RRULE in English.
  ///
  /// `Daily`, `Every 2 weeks on Monday and Thursday`, `Weekly on weekdays`, `Monthly on day 15`,
  /// `Monthly on the last Friday`, `Annually`, then `, 6 times` or `, until Dec 18, 2026` (a UTC
  /// `UNTIL` as its date in `timeZone`). Rules it can't describe (other frequencies) give
  /// `Repeats`.
  public static func recurrenceText(_ rrule: String, timeZone: TimeZone = .current) -> String {
    var parts: [String: String] = [:]
    let body =
      rrule.prefixMatch(of: /(?i)RRULE:/).map { match in String(rrule[match.range.upperBound...]) }
      ?? rrule
    for pair in body.split(separator: ";", omittingEmptySubsequences: false) {
      guard let equals = pair.firstIndex(of: "="), equals > pair.startIndex else { continue }
      parts[pair[..<equals].uppercased()] = pair[pair.index(after: equals)...].uppercased()
    }
    let requested = parts["INTERVAL"].map { text in Double(JavaScriptText.trim(text)) ?? 0 } ?? 1
    let interval = max(1, requested == 0 || requested.isNaN ? 1 : requested)
    let days = (parts["BYDAY"] ?? "").split(separator: ",").map(String.init)
    let units: [String: (String, String)] = [
      "DAILY": ("Daily", "days"), "WEEKLY": ("Weekly", "weeks"), "MONTHLY": ("Monthly", "months"),
      "YEARLY": ("Annually", "years"),
    ]
    let frequency = parts["FREQ"] ?? ""
    guard let unit = units[frequency] else { return "Repeats" }
    var sentence = interval == 1 ? unit.0 : "Every \(DarkMail.jsNumber(interval)) \(unit.1)"
    if frequency == "WEEKLY" && !days.isEmpty {
      let plain = days.map { day in String(day.suffix(2)) }
      let weekdays = ["MO", "TU", "WE", "TH", "FR"]
      sentence +=
        plain.count == 5 && weekdays.allSatisfy(plain.contains)
        ? " on weekdays" : " on \(englishList(plain.map { day in dayNames[day] ?? day }))"
    } else if frequency == "MONTHLY" {
      let monthDay = parts["BYMONTHDAY"]
      let positioned =
        days.count == 1 ? days[0].wholeMatch(of: /([+-]?[0-9])?(MO|TU|WE|TH|FR|SA|SU)/) : nil
      let position =
        positioned?.1.map { text in text.replacingOccurrences(of: "+", with: "") }
        ?? parts["BYSETPOS"]
      if let monthDay, monthDay.wholeMatch(of: /[0-9]+/) != nil {
        sentence += " on day \(Int(monthDay) ?? 0)"
      } else if monthDay == "-1" {
        sentence += " on the last day"
      } else if let positioned, let position, let ordinal = ordinals[position] {
        sentence += " on the \(ordinal) \(dayNames[String(positioned.2)] ?? "")"
      }
    }
    if let count = parts["COUNT"], count.wholeMatch(of: /[0-9]+/) != nil {
      let times = Int(count) ?? 0
      sentence += times == 1 ? ", once" : ", \(times) times"
    } else if let until = parts["UNTIL"], let date = untilText(until, timeZone) {
      sentence += ", until \(date)"
    }
    return sentence
  }

  /// text escaped for an iCalendar TEXT value.
  public static func escapeText(_ value: String) -> String {
    var out = ""
    var afterCarriageReturn = false
    for scalar in value.unicodeScalars {
      if afterCarriageReturn && scalar == "\n" {
        afterCarriageReturn = false
        continue
      }
      afterCarriageReturn = scalar == "\r"
      switch scalar {
      case "\\": out += "\\\\"
      case ";": out += "\\;"
      case ",": out += "\\,"
      case "\r", "\n": out += "\\n"
      default: out.unicodeScalars.append(scalar)
      }
    }
    return out
  }

  /// a parameter value: quoted when it holds `:`, `;` or `,`; quotes and line breaks dropped.
  private static func parameterValue(_ value: String) -> String {
    let clean = String(
      String.UnicodeScalarView(
        value.unicodeScalars.filter { scalar in scalar != "\"" && scalar != "\r" && scalar != "\n" }
      ))
    return clean.contains(where: { character in ":;,".contains(character) })
      ? "\"\(clean)\"" : clean
  }

  /// fold a content line at 75 octets (RFC 5545 3.1), never inside a UTF-8 sequence.
  public static func foldLine(_ line: String) -> String {
    var pieces: [String] = []
    var current = String.UnicodeScalarView()
    var octets = 0
    for scalar in line.unicodeScalars {
      let size = MimeEncoding.utf8Length(scalar.value)
      let limit = pieces.isEmpty ? 75 : 74
      if octets + size > limit {
        pieces.append(String(current))
        current = String.UnicodeScalarView()
        octets = 0
      }
      current.append(scalar)
      octets += size
    }
    pieces.append(String(current))
    return pieces.joined(separator: "\(crlf) ")
  }

  private static func basicUtc(_ utc: String) -> String {
    utc.replacing(/[-:]/, with: "").replacing(/\.\d+/, with: "", maxReplacements: 1)
  }

  private static func timeProperty(_ name: String, _ time: EventTime) -> String {
    switch time {
    case .date(let date): "\(name);VALUE=DATE:\(date.replacingOccurrences(of: "-", with: ""))"
    case .dateTime(let utc, _): "\(name):\(basicUtc(utc))"
    }
  }

  private static func personProperty(
    _ name: String, _ who: CalendarPerson, _ parameters: [String]
  ) throws(InvalidAddressError) -> String {
    guard PlainAddress.isPlainAddress(who.email) else {
      throw InvalidAddressError(address: who.email)
    }
    let cn = JavaScriptText.trim(who.name).isEmpty ? [] : ["CN=\(parameterValue(who.name))"]
    return "\(([name] + parameters + cn).joined(separator: ";")):mailto:\(who.email)"
  }

  /// the iCalendar REPLY (RFC 5546) for an RSVP.
  ///
  /// VCALENDAR with PRODID, VERSION, CALSCALE and METHOD:REPLY, and one VEVENT with DTSTART and
  /// DTEND (UTC, or VALUE=DATE), DTSTAMP (`now`, UTC, whole seconds), ORGANIZER, UID, RECURRENCE-ID
  /// (when answering one occurrence), the user's ATTENDEE with PARTSTAT, COMMENT (when given),
  /// SEQUENCE and SUMMARY, copied from the invite. CRLF line ends, lines folded at 75 octets.
  /// Throws ``MissingOrganizerError`` when the event has no organizer to reply to, and
  /// ``InvalidAddressError`` when the organizer's or attendee's address isn't a plain address.
  public static func buildReply(_ input: ReplyInput) throws -> String {
    let event = input.event
    guard let organizer = event.organizer else { throw MissingOrganizerError() }
    var lines = [
      "BEGIN:VCALENDAR", "PRODID:\(prodid)", "VERSION:2.0", "CALSCALE:GREGORIAN", "METHOD:REPLY",
      "BEGIN:VEVENT", timeProperty("DTSTART", event.start), timeProperty("DTEND", event.end),
      "DTSTAMP:\(basicUtc(isoUtc(input.now)))", try personProperty("ORGANIZER", organizer, []),
      "UID:\(escapeText(event.uid))",
    ]
    if let recurrenceId = event.recurrenceId {
      lines.append(timeProperty("RECURRENCE-ID", recurrenceId))
    }
    lines.append(
      try personProperty("ATTENDEE", input.attendee, ["PARTSTAT=\(input.partstat.rawValue)"]))
    if let comment = input.comment, !JavaScriptText.trim(comment).isEmpty {
      lines.append("COMMENT:\(escapeText(JavaScriptText.trim(comment)))")
    }
    lines += [
      "SEQUENCE:\(event.sequence)", "SUMMARY:\(escapeText(event.summary))", "END:VEVENT",
      "END:VCALENDAR",
    ]
    return lines.map(foldLine).joined(separator: crlf) + crlf
  }

  private static let replySubjects: [ReplyPartstat: String] = [
    .accepted: "Accepted", .tentative: "Tentatively accepted", .declined: "Declined",
  ]

  private static let replyVerbs: [ReplyPartstat: String] = [
    .accepted: "accepted", .tentative: "tentatively accepted", .declined: "declined",
  ]

  /// the message an RSVP by mail is sent as.
  ///
  /// to the organizer, subject `Accepted: …`, `Tentatively accepted: …` or `Declined: …`, and a
  /// one-line body; its calendar part is ``buildReply(_:)``. Line breaks and other whitespace runs
  /// in the subject become one space. Throws ``MissingOrganizerError`` without an organizer, and
  /// ``InvalidAddressError`` when the organizer's address isn't a plain address.
  public static func replyMail(_ input: ReplyInput) throws -> ReplyMail {
    guard let organizer = input.event.organizer else { throw MissingOrganizerError() }
    guard PlainAddress.isPlainAddress(organizer.email) else {
      throw InvalidAddressError(address: organizer.email)
    }
    let name = JavaScriptText.trim(input.attendee.name)
    let who = name.isEmpty ? input.attendee.email : name
    let comment = JavaScriptText.trim(input.comment ?? "")
    let subject = JavaScriptText.trim(
      JavaScriptText.collapseWhitespace(
        "\(replySubjects[input.partstat] ?? ""): \(input.event.summary)"))
    return ReplyMail(
      to: Mailbox(name: organizer.name, email: organizer.email), subject: subject,
      markdown: "\(who) has \(replyVerbs[input.partstat] ?? "") this invitation."
        + (comment.isEmpty ? "" : "\n\n\(comment)"))
  }
}
