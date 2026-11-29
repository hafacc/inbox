import Foundation
import Testing

@testable import InboxCore

@Suite struct SendDoneFixtureTests {
  private func choice(_ value: JSONValue?) throws -> SendChoice? {
    if let value, value != .null {
      return SendChoice(
        label: try #require(value["label"]?.stringValue),
        done: try #require(value["done"]?.boolValue as Bool?))
    } else {
      return nil
    }
  }

  @Test func choices() throws {
    for testCase in try fixtureCases(fixture("send-done-fixtures.json"), "choices") {
      let expect = try #require(testCase["expect"])
      let expected = SendChoices(
        primary: try #require(try choice(expect["primary"])),
        other: try choice(expect["other"]),
        scheduleDone: expect["scheduleDone"]?.boolValue)
      let actual = SendDone.choices(
        inThread: try #require(testCase["inThread"]?.boolValue as Bool?),
        sendMarksDone: try #require(testCase["sendMarksDone"]?.boolValue as Bool?))
      #expect(actual == expected, caseName(testCase))
    }
  }
}
