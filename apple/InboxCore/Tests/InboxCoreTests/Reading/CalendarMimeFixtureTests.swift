import Foundation
import Testing

@testable import InboxCore

@Suite struct CalendarMimeFixtureTests {
  @Test func mime() throws {
    let cases = try #require(try fixture("calendar-fixtures.json")["mime"]?.arrayValue)
    #expect(!cases.isEmpty)
    let inputs = try ComposeFixtureTests()
    for testCase in cases {
      let input = try inputs.mimeInput(try #require(testCase["input"]))
      let expected = try #require(testCase["expect"]).decode([String].self)
      #expect(
        try Compose.buildMime(input, timeZone: newYork) == expected.joined(separator: "\r\n"),
        caseName(testCase))
    }
  }
}
