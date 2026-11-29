import Foundation
import Testing

@testable import InboxCore

/// the schedule-send sections of `send-fixtures.json` (those `send-suggest.spec.ts` reads).
@Suite struct SendSuggestFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("send-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  @Test func outboxShown() throws {
    for testCase in try section("outboxShown") {
      let docs = try (testCase["docs"]?.arrayValue ?? []).map { doc in
        OutboxTiming(
          status: try #require(doc["status"]?.stringValue),
          sendAt: try #require(doc["sendAt"]?.int64Value))
      }
      let now = try #require(testCase["nowMs"]?.int64Value)
      #expect(
        SendSuggest.outboxShownAt(docs, now: now) == testCase["expect"]?.int64Value,
        caseName(testCase))
    }
  }

  @Test func rows() throws {
    for testCase in try section("rows") {
      let rows = SendSuggest.sendRows(
        snoozePartitions(testCase), try snoozeLocal(testCase["now"]?.stringValue),
        timeZone: newYork)
      let expected = testCase["expect"]?.arrayValue ?? []
      #expect(rows.count == expected.count, caseName(testCase))
      for (row, want) in zip(rows, expected) {
        #expect(row.keyId == want["keyId"]?.stringValue, caseName(testCase))
        #expect(row.time == (try snoozeLocal(want["timeLocal"]?.stringValue)), caseName(testCase))
        #expect(row.text == want["text"]?.stringValue, caseName(testCase))
        #expect(row.icon.rawValue == want["icon"]?.stringValue, caseName(testCase))
        #expect(row.learned == want["learned"]?.boolValue, caseName(testCase))
      }
    }
  }

  @Test func shift() throws {
    for testCase in try section("shift") {
      let unit = try #require(testCase["unit"]?.doubleValue)
      let maxMinutes = try #require(testCase["maxMinutes"]?.intValue)
      #expect(
        SendSuggest.shiftMinutes(unit, maxMinutes) == testCase["minutes"]?.intValue,
        "\(unit) within \(maxMinutes)")
    }
  }

  @Test func random() throws {
    for testCase in try section("random") {
      let seed = try #require(testCase["seed"]?.int64Value)
      let random = SendSuggest.seededRandom(seed)
      let first = (testCase["first"]?.arrayValue ?? []).compactMap(\.doubleValue)
      #expect(first.map { _ in random() } == first, "seed \(seed)")
    }
  }

  @Test func vary() throws {
    for testCase in try section("vary") {
      let times = try (testCase["timesLocal"]?.arrayValue ?? []).map { iso in
        try snoozeLocal(iso.stringValue)
      }
      let shifted = SendSuggest.varySendTimes(
        times, try snoozeLocal(testCase["now"]?.stringValue),
        SendSuggest.seededRandom(try #require(testCase["seed"]?.int64Value)),
        try #require(testCase["maxMinutes"]?.intValue))
      let expected = try (testCase["expect"]?.arrayValue ?? []).map { entry in
        SendShiftedTime(
          chosenAt: try snoozeLocal(entry["chosenAtLocal"]?.stringValue),
          sendAt: try snoozeLocal(entry["sendAtLocal"]?.stringValue))
      }
      #expect(shifted == expected, caseName(testCase))
    }
  }

  @Test func setting() throws {
    for testCase in try section("setting") {
      let setting = SendSuggest.varySetting(testCase["settings"]?.objectValue)
      #expect(
        setting.enabled == testCase["expect"]?["enabled"]?.boolValue,
        "\(String(describing: testCase["settings"]))")
      #expect(
        setting.maxMinutes == testCase["expect"]?["maxMinutes"]?.intValue,
        "\(String(describing: testCase["settings"]))")
    }
  }
}
