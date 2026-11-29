import Foundation
import Testing

@testable import InboxCore

@Suite struct TagFixtureTests {
  @Test func cases() throws {
    for testCase in try fixtureCases(fixture("tag-fixtures.json"), "cases") {
      let text = try #require(testCase["in"]?.stringValue)
      let expected = try #require(testCase["tags"]).decode([[Int]].self)
      #expect(
        Tags.parseTags(text).map { tag in [tag.start, tag.end] } == expected, caseName(testCase))
    }
  }
}
