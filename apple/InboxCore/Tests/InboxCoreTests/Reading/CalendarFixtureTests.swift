import Foundation
import Testing

@testable import InboxCore

@Suite struct CalendarFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("calendar-fixtures.json")
  }

  private func crlf(_ lines: [String]) -> String {
    lines.joined(separator: "\r\n") + "\r\n"
  }

  private func inviteText(_ name: String) throws -> String {
    crlf(try readingDecode(cases["invites"]?[name], as: [String].self))
  }

  private func invite(_ name: String) throws -> CalendarInvite {
    try #require(ICalendar.parseCalendar(try inviteText(name), defaultTimeZone: newYork))
  }

  private func zone(_ value: JSONValue?) throws -> TimeZone {
    try #require(value?.stringValue.flatMap(TimeZone.init(identifier:)))
  }

  private func replyInput(_ testCase: JSONValue) throws -> ReplyInput {
    let event = try invite(try #require(testCase["invite"]?.stringValue))
      .events[try #require(testCase["event"]?.intValue)]
    let now = try #require(
      testCase["now"]?.stringValue.flatMap { text in
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
      })
    return ReplyInput(
      event: event, attendee: try readingDecode(testCase["attendee"], as: CalendarPerson.self),
      partstat: try readingDecode(testCase["partstat"], as: ReplyPartstat.self),
      now: Int64((now.timeIntervalSince1970 * 1000).rounded()),
      comment: testCase["comment"]?.stringValue)
  }

  @Test func parse() throws {
    let all = try fixtureCases(cases, "parse")
    #expect(!all.isEmpty)
    for testCase in all {
      let name = try #require(testCase["invite"]?.stringValue)
      let expected = try readingDecode(testCase["expect"], as: CalendarInvite?.self)
      let parsed = ICalendar.parseCalendar(
        try inviteText(name), defaultTimeZone: try zone(testCase["defaultTimeZone"]))
      #expect(parsed == expected, "\(name)")
    }
  }

  @Test func recurrence() throws {
    for testCase in try fixtureCases(cases, "recurrence") {
      let rrule = try #require(testCase["rrule"]?.stringValue)
      #expect(
        ICalendar.recurrenceText(rrule, timeZone: try zone(testCase["timeZone"]))
          == testCase["expect"]?.stringValue, "\(rrule)")
    }
  }

  @Test func eventWhen() throws {
    for testCase in try fixtureCases(cases, "when") {
      let start = try readingDecode(testCase["start"], as: EventTime.self)
      let end = try readingDecode(testCase["end"], as: EventTime.self)
      #expect(
        ICalendar.eventWhenText(start: start, end: end, timeZone: try zone(testCase["timeZone"]))
          == testCase["expect"]?.stringValue, "\(testCase["expect"]?.stringValue ?? "?")")
    }
  }

  @Test func reply() throws {
    for testCase in try fixtureCases(cases, "reply") {
      let input = try replyInput(testCase)
      let expected = crlf(try readingDecode(testCase["expect"], as: [String].self))
      #expect(try ICalendar.buildReply(input) == expected, caseName(testCase))
      #expect(
        try ICalendar.replyMail(input) == readingDecode(testCase["mail"], as: ReplyMail.self),
        caseName(testCase))
    }
  }

  @Test func replyRefused() throws {
    for testCase in try fixtureCases(cases, "replyRefused") {
      let input = try replyInput(testCase)
      #expect(throws: InvalidAddressError.self, caseName(testCase)) {
        try ICalendar.buildReply(input)
      }
    }
  }

  @Test func fold() throws {
    for testCase in try fixtureCases(cases, "fold") {
      let line = try #require(testCase["line"]?.stringValue)
      let expected = try readingDecode(testCase["expect"], as: [String].self)
      #expect(ICalendar.foldLine(line) == expected.joined(separator: "\r\n"), "\(line)")
    }
  }

  @Test func replyLinesFitInSeventyFiveOctets() throws {
    for testCase in try fixtureCases(cases, "reply") {
      for line in try readingDecode(testCase["expect"], as: [String].self) {
        #expect(line.utf8.count <= 75, "\(line)")
      }
    }
  }

  @Test func aReplyParsesBackWithTheAnswer() throws {
    let event = try #require(ICalendar.primaryEvent(try invite("google")))
    let own = try #require(ICalendar.findAttendee(event, ownAddresses: ["Maya.Chen@example.org"]))
    #expect(own.email == "maya.chen@example.org")
    let text = try ICalendar.buildReply(
      ReplyInput(event: event, attendee: own.person, partstat: .tentative, now: 0, comment: nil))
    let utc = try #require(TimeZone(identifier: "UTC"))
    let reply = try #require(ICalendar.parseCalendar(text, defaultTimeZone: utc))
    #expect(reply.method == "REPLY")
    let answered = try #require(reply.events.first)
    #expect(answered.uid == event.uid)
    #expect(answered.start == .dateTime(utc: "2026-11-10T17:00:00Z", timeZone: "UTC"))
    #expect(
      answered.attendees == [
        Attendee(
          email: own.email, name: own.name, partstat: "TENTATIVE", role: own.role,
          kind: own.kind, rsvp: false)
      ])
  }

  @Test func theEventShownHasNoRecurrenceId() throws {
    let both = try invite("googleException").events + invite("google").events
    let shown = ICalendar.primaryEvent(
      CalendarInvite(method: nil, events: both.reversed()))
    #expect(shown?.recurrenceId == nil)
  }

  @Test func noOrganizerNoReply() throws {
    let event = try invite("floatingAndWindowsName").events[0]
    #expect(throws: MissingOrganizerError.self) {
      try ICalendar.buildReply(
        ReplyInput(
          event: event, attendee: CalendarPerson(email: "a@b.example", name: ""),
          partstat: .accepted, now: 0, comment: nil))
    }
  }
}
