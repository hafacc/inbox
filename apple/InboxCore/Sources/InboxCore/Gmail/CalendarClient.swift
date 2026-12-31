import Foundation

/// a start or end of a Google Calendar event: `dateTime` (RFC 3339) or an all-day `date`.
public struct CalendarEventTime: Codable, Sendable, Hashable {
  /// timed start or end, RFC 3339.
  public var dateTime: String?
  /// all-day date, `yyyy-mm-dd`.
  public var date: String?
  /// IANA time zone.
  public var timeZone: String?
}

/// one attendee of a Google Calendar event.
public struct CalendarAttendee: Codable, Sendable, Hashable {
  /// the attendee's address.
  public var email: String?
  /// whether this is the user.
  public var `self`: Bool?
  /// `needsAction`, `accepted`, `tentative` or `declined`.
  public var responseStatus: String?
}

/// a Google Calendar event, reduced to what an invite reads.
public struct GoogleCalendarEvent: Codable, Sendable, Hashable, Identifiable {
  /// event id.
  public var id: String
  /// `confirmed`, `tentative` or `cancelled`.
  public var status: String?
  /// title.
  public var summary: String?
  /// iCalendar UID.
  public var iCalUID: String?
  /// start.
  public var start: CalendarEventTime?
  /// end.
  public var end: CalendarEventTime?
  /// attendees.
  public var attendees: [CalendarAttendee]?
  /// `opaque` or `transparent` (busy or free).
  public var transparency: String?

  /// an event with these fields.
  public init(
    id: String, status: String? = nil, summary: String? = nil, iCalUID: String? = nil,
    start: CalendarEventTime? = nil, end: CalendarEventTime? = nil,
    attendees: [CalendarAttendee]? = nil, transparency: String? = nil
  ) {
    self.id = id
    self.status = status
    self.summary = summary
    self.iCalUID = iCalUID
    self.start = start
    self.end = end
    self.attendees = attendees
    self.transparency = transparency
  }

  /// the user's own answer, or nil when not invited.
  public var selfResponse: String? { attendees?.first { $0.`self` == true }?.responseStatus }
}

/// a page of `events.list` or `events.instances`.
struct CalendarEventList: Decodable {
  var items: [GoogleCalendarEvent]?
}

/// the Google Calendar calls an invite makes: find its event and answer it.
public struct CalendarClient: Sendable {
  static let base = "https://www.googleapis.com/calendar/v3/calendars/primary"

  private let tokens: any TokenSource
  private let transport: any HTTPTransport

  /// a client calling Google Calendar with tokens from `tokens` over `transport`.
  public init(tokens: any TokenSource, transport: any HTTPTransport = URLSessionTransport()) {
    self.tokens = tokens
    self.transport = transport
  }

  // an instant as Calendar's RFC 3339 parameters take it.
  private static func rfc3339(_ epochMs: Int64) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: Date(timeIntervalSince1970: Double(epochMs) / 1000))
  }

  private func list(_ path: String, _ parameters: [(String, String)]) async throws
    -> [GoogleCalendarEvent]
  {
    let data = try await googleRequest(
      tokens: tokens, transport: transport, method: "GET",
      url: Self.base + path + "?" + queryString(parameters))
    return try googleDecoder.decode(CalendarEventList.self, from: data).items ?? []
  }

  /// the event in the user's primary calendar with this iCalendar UID, or the one occurrence
  /// starting at `occurrenceStart` (epoch ms) when the invite answers one occurrence; nil when
  /// Google hasn't added it.
  public func findEvent(iCalUID: String, occurrenceStart: Int64? = nil) async throws
    -> GoogleCalendarEvent?
  {
    let found = try await list(
      "/events", [("iCalUID", iCalUID), ("showDeleted", "false")]
    ).first { event in event.status != "cancelled" }
    if let found, let occurrenceStart {
      let instances = try await list(
        "/events/\(queryEncoded(found.id))/instances",
        [("originalStart", Self.rfc3339(occurrenceStart))])
      return instances.first ?? found
    } else {
      return found
    }
  }

  /// the user's busy events overlapping `start` to `end` (epoch ms), other than the one with
  /// `exceptICalUID`: not canceled, free, all-day or declined.
  public func overlapping(start: Int64, end: Int64, exceptICalUID: String?) async throws
    -> [GoogleCalendarEvent]
  {
    try await list(
      "/events",
      [
        ("timeMin", Self.rfc3339(start)), ("timeMax", Self.rfc3339(end)),
        ("singleEvents", "true"), ("orderBy", "startTime"), ("maxResults", "10"),
      ]
    ).filter { event in
      event.status != "cancelled" && event.transparency != "transparent"
        && event.iCalUID != exceptICalUID && event.start?.dateTime != nil
        && event.selfResponse != "declined"
    }
  }

  /// answer an event as the user (`accepted`, `tentative` or `declined`).
  public func respond(to event: GoogleCalendarEvent, status: String) async throws
    -> GoogleCalendarEvent
  {
    struct Body: Encodable { var attendees: [CalendarAttendee] }
    let attendees = (event.attendees ?? []).map { attendee in
      var answered = attendee
      if attendee.`self` == true { answered.responseStatus = status }
      return answered
    }
    let data = try await googleRequest(
      tokens: tokens, transport: transport, method: "PATCH",
      url: Self.base + "/events/\(queryEncoded(event.id))?sendUpdates=all",
      body: try JSONEncoder().encode(Body(attendees: attendees)))
    return try googleDecoder.decode(GoogleCalendarEvent.self, from: data)
  }
}
