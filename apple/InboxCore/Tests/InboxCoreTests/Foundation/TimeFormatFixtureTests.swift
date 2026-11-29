import Foundation
import Testing

@testable import InboxCore

@Suite struct TimeFormatFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("time-format-fixtures.json")
  }

  private func check(
    _ section: String, _ format: (Int64, Int64, TimeZone) -> String
  ) throws {
    let dated = try #require(cases[section]?.arrayValue)
    #expect(!dated.isEmpty, Comment(rawValue: section))
    for testCase in dated {
      let dateText = try #require(testCase["date"]?.stringValue)
      let nowText = try #require(testCase["now"]?.stringValue)
      let date = try #require(LocalTime.toEpoch(dateText, timeZone: newYork))
      let now = try #require(LocalTime.toEpoch(nowText, timeZone: newYork))
      #expect(
        format(date, now, newYork) == testCase["expect"]?.stringValue,
        Comment(rawValue: "\(section) \(dateText) at \(nowText)"))
    }
  }

  @Test func listDate() throws {
    try check("listDate") { date, now, zone in
      TimeFormat.formatListDate(date, now: now, timeZone: zone)
    }
  }

  @Test func messageDate() throws {
    try check("messageDate") { date, now, zone in
      TimeFormat.formatMessageDate(date, now: now, timeZone: zone)
    }
  }

  @Test func wakeTime() throws {
    try check("wakeTime") { date, now, zone in
      TimeFormat.formatWakeTime(date, now: now, timeZone: zone)
    }
  }

  @Test func lapsedMarker() throws {
    try check("lapsedMarker") { date, now, zone in
      TimeFormat.lapsedMarker(date, now: now, timeZone: zone)
    }
  }

  @Test func size() throws {
    let sizes = try #require(cases["size"]?.arrayValue)
    #expect(!sizes.isEmpty)
    for testCase in sizes {
      let bytes = try #require(testCase["bytes"]?.int64Value)
      #expect(TimeFormat.formatSize(bytes) == testCase["expect"]?.stringValue, "\(bytes)")
    }
  }

  @Test func clockTimesAre24Hour() throws {
    let evening = try #require(LocalTime.toEpoch("2026-11-02T19:05:00", timeZone: newYork))
    let midnight = try #require(LocalTime.toEpoch("2026-11-02T00:00:00", timeZone: newYork))
    #expect(TimeFormat.formatClock(evening, timeZone: newYork) == "19:05")
    #expect(TimeFormat.formatClock(midnight, timeZone: newYork) == "00:00")
  }

  @Test func pickedTimeNamesTheDay() throws {
    let morning = try #require(LocalTime.toEpoch("2026-11-07T10:00:00", timeZone: newYork))
    let evening = try #require(LocalTime.toEpoch("2026-11-07T21:30:00", timeZone: newYork))
    #expect(TimeFormat.formatPickedTime(morning, timeZone: newYork) == "Sat, Nov 7 at 10:00")
    #expect(TimeFormat.formatPickedTime(evening, timeZone: newYork) == "Sat, Nov 7 at 21:30")
  }
}
