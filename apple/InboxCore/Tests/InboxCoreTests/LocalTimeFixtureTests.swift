import Foundation
import Testing

@testable import InboxCore

@Suite struct LocalTimeFixtureTests {
  let cases: JSONValue
  let zone: TimeZone

  init() throws {
    cases = try fixture("local-time-fixtures.json")
    zone = try #require(cases["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
  }

  @Test func toIso() throws {
    for testCase in try fixtureCases(cases, "toIso") {
      let epoch = try #require(testCase["epoch"]?.int64Value)
      #expect(
        LocalTime.toIso(epoch, timeZone: zone) == testCase["iso"]?.stringValue, caseName(testCase))
    }
  }

  @Test func toEpoch() throws {
    for testCase in try fixtureCases(cases, "toEpoch") {
      let iso = try #require(testCase["iso"]?.stringValue)
      #expect(
        LocalTime.toEpoch(iso, timeZone: zone) == testCase["epoch"]?.int64Value, caseName(testCase))
    }
  }

  @Test func isLocalIso() throws {
    for testCase in try fixtureCases(cases, "isLocalIso") {
      let value = testCase["value"]?.stringValue ?? ""
      let isString = testCase["value"]?.stringValue != nil
      #expect(
        (isString && LocalTime.isLocalIso(value)) == testCase["valid"]?.boolValue,
        caseName(testCase))
    }
  }
}
