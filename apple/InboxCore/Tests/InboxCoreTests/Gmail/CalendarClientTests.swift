import Foundation
import Testing

@testable import InboxCore

private func answer(_ text: String) -> HTTPResponse {
  HTTPResponse(status: 200, body: Data(text.utf8))
}

@Test func findEventSkipsCanceledCopiesAndFindsTheOccurrence() async throws {
  let transport = ScriptedTransport([
    answer(#"{"items":[{"id":"gone","status":"cancelled"},{"id":"series","status":"confirmed"}]}"#),
    answer(#"{"items":[{"id":"series_20261110T170000Z","status":"confirmed"}]}"#),
  ])
  let client = CalendarClient(tokens: CountingTokens(), transport: transport)
  let found = try await client.findEvent(iCalUID: "uid@example", occurrenceStart: 1_794_330_000_000)
  #expect(found?.id == "series_20261110T170000Z")
  let instances = try #require(transport.requests.last?.url?.absoluteString)
  #expect(instances.contains("/events/series/instances?originalStart="))
  #expect(
    instances.contains("2026-11-10T17:00:00Z") || instances.contains("2026-11-10T17%3A00%3A00Z"))
}

@Test func overlappingKeepsOnlyBusyTimedEventsOfOthers() async throws {
  let transport = ScriptedTransport([
    answer(
      #"{"items":[{"id":"a","summary":"Standup","start":{"dateTime":"2026-11-10T17:00:00Z"}},"#
        + #"{"id":"b","iCalUID":"uid@example","start":{"dateTime":"2026-11-10T17:00:00Z"}},"#
        + #"{"id":"c","transparency":"transparent","start":{"dateTime":"2026-11-10T17:00:00Z"}},"#
        + #"{"id":"d","start":{"date":"2026-11-10"}},"#
        + #"{"id":"e","status":"cancelled","start":{"dateTime":"2026-11-10T17:00:00Z"}},"#
        + #"{"id":"f","start":{"dateTime":"2026-11-10T17:00:00Z"},"#
        + #""attendees":[{"self":true,"responseStatus":"declined"}]}]}"#)
  ])
  let client = CalendarClient(tokens: CountingTokens(), transport: transport)
  let busy = try await client.overlapping(
    start: 1_794_330_000_000, end: 1_794_333_600_000, exceptICalUID: "uid@example")
  #expect(busy.map(\.id) == ["a"])
  let url = try #require(transport.requests.last?.url?.absoluteString)
  #expect(url.contains("singleEvents=true"))
}

@Test func eventTimesStartAsEpochMs() {
  #expect(
    EventTime.dateTime(utc: "2026-11-10T17:00:00Z", timeZone: nil).epochStart() == 1_794_330_000_000
  )
  #expect(
    EventTime.date("2026-11-10").epochStart(zone: TimeZone(identifier: "UTC")!)
      == 1_794_268_800_000)
}

@Test func anAllDayStartWhoseMidnightIsSkippedMovesForward() {
  #expect(
    EventTime.date("2026-09-06").epochStart(zone: TimeZone(identifier: "America/Santiago")!)
      == 1_788_667_200_000)
  #expect(
    EventTime.date("2026-03-08").epochStart(zone: TimeZone(identifier: "America/Havana")!)
      == 1_772_946_000_000)
}
