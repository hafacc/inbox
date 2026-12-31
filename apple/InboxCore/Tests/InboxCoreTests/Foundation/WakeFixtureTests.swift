import Foundation
import Testing

@testable import InboxCore

@Suite struct WakeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("wake-fixtures.json")
  }

  private func map(_ value: JSONValue?) throws -> [String: String] {
    try value?.decode([String: String].self) ?? [:]
  }

  @Test func lapseWindow() throws {
    let window = try #require(cases["window"]?.arrayValue)
    #expect(!window.isEmpty)
    for testCase in window {
      let snoozeUntil = testCase["snoozeUntil"]?.int64Value
      let now = try #require(testCase["now"]?.int64Value)
      #expect(
        Wake.inLapseWindow(snoozeUntil, now: now) == testCase["inWindow"]?.boolValue,
        caseName(testCase))
      #expect(
        Wake.recentlyLapsed(snoozeUntil, now: now) == testCase["recentlyLapsed"]?.boolValue,
        caseName(testCase))
    }
  }

  @Test func scanStart() throws {
    let start = try #require(cases["start"]?.arrayValue)
    #expect(!start.isEmpty)
    for testCase in start {
      let expected = try testCase["expect"].flatMap { value in
        value.isNull ? nil : try value.decode(ScanStart.self)
      }
      #expect(
        Wake.scanStart(
          try map(testCase["watermarks"]),
          unfinishedStart: testCase["unfinishedStart"]?.stringValue) == expected,
        caseName(testCase))
    }
  }

  @Test func stillFound() throws {
    let still = try #require(cases["still"]?.arrayValue)
    #expect(!still.isEmpty)
    for testCase in still {
      let found = try #require(testCase["found"]).decode([String].self)
      let expected = try #require(testCase["expect"]).decode([String].self)
      let kept = Wake.stillFound(
        Set(found), scanned: try map(testCase["scanned"]), current: try map(testCase["current"]))
      #expect(found.filter(kept.contains) == expected, caseName(testCase))
      #expect(kept.count == expected.count, caseName(testCase))
    }
  }

  @Test func historyIdsCompareAsBigIntegers() {
    #expect(Wake.compareHistoryIds("9", "10") == -1)
    #expect(Wake.compareHistoryIds("9007199254740993", "9007199254740992") == 1)
    #expect(Wake.compareHistoryIds("42", "42") == 0)
    #expect(Wake.lowestHistoryId(["100", "99", "1000"]) == "99")
    #expect(Wake.lowestHistoryId([]) == nil)
  }
}
