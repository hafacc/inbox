import Foundation
import Testing

@testable import InboxCore

@Suite struct UnsubscribeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("unsubscribe-fixtures.json")
  }

  @Test func parse() throws {
    let all = try fixtureCases(cases, "parse")
    #expect(!all.isEmpty)
    for testCase in all {
      let expected = try readingDecode(testCase["expect"], as: UnsubscribeOptions.self)
      let parsed = Unsubscribe.parseUnsubscribe(
        testCase["listUnsubscribe"]?.stringValue, testCase["listUnsubscribePost"]?.stringValue)
      #expect(parsed == expected, caseName(testCase))
    }
  }
}
