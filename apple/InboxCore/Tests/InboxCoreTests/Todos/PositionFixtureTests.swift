import Foundation
import Testing

@testable import InboxCore

@Suite struct PositionFixtureTests {
  let fixtures: JSONValue

  init() throws {
    fixtures = try fixture("position-fixtures.json")
  }

  private func cases(_ section: String) throws -> [JSONValue] {
    try fixtureCases(fixtures, section)
  }

  private func optionalText(_ value: JSONValue?) -> String? {
    value?.stringValue
  }

  @Test func timeKey() throws {
    for testCase in try cases("timeKey") {
      let epoch = try #require(testCase["epoch"]?.doubleValue)
      let key = testCase["key"]?.stringValue
      #expect(TodoPosition.timeKey(fractional: epoch) == key, "\(epoch)")
      if let whole = Int64(exactly: epoch) {
        #expect(TodoPosition.timeKey(whole) == key, "\(epoch)")
      }
    }
  }

  @Test func idKey() throws {
    for testCase in try cases("idKey") {
      let id = try #require(testCase["id"]?.stringValue)
      #expect(TodoPosition.idKey(id) == testCase["key"]?.stringValue, "\(id)")
    }
  }

  @Test func readPosition() throws {
    for testCase in try cases("readPosition") {
      #expect(
        TodoPosition.readPosition(testCase["in"]) == optionalText(testCase["out"]),
        "\(String(describing: testCase["in"]))")
    }
  }

  @Test func between() throws {
    for testCase in try cases("between") {
      let lo = try #require(testCase["lo"]?.stringValue)
      let hi = try #require(testCase["hi"]?.stringValue)
      #expect(TodoPosition.between(lo, hi) == optionalText(testCase["out"]), "\(lo) \(hi)")
    }
  }

  @Test func positionBetween() throws {
    for testCase in try cases("positionBetween") {
      let lo = try #require(testCase["lo"]?.stringValue)
      let hi = try #require(testCase["hi"]?.stringValue)
      let id = try #require(testCase["id"]?.stringValue)
      #expect(
        TodoPosition.positionBetween(lo, hi, id: id) == optionalText(testCase["out"]),
        "\(lo) \(hi)")
    }
  }

  @Test func positionAbove() throws {
    for testCase in try cases("positionAbove") {
      let lo = try #require(testCase["lo"]?.stringValue)
      let id = try #require(testCase["id"]?.stringValue)
      #expect(TodoPosition.positionAbove(lo, id: id) == optionalText(testCase["out"]), "\(lo)")
    }
  }

  @Test func positionBelow() throws {
    for testCase in try cases("positionBelow") {
      let hi = try #require(testCase["hi"]?.stringValue)
      let id = try #require(testCase["id"]?.stringValue)
      #expect(TodoPosition.positionBelow(hi, id: id) == optionalText(testCase["out"]), "\(hi)")
    }
  }
}
