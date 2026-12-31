import Foundation
import Testing

@testable import InboxCore

@Suite struct RecentSearchFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("recent-search-fixtures.json")
  }

  @Test func add() throws {
    for testCase in try fixtureCases(cases, "add") {
      let recent = try #require(testCase["recent"]).decode([String].self)
      let query = try #require(testCase["query"]?.stringValue)
      #expect(
        RecentSearches.addRecentSearch(recent, query: query)
          == (try #require(testCase["expect"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func remove() throws {
    for testCase in try fixtureCases(cases, "remove") {
      let recent = try #require(testCase["recent"]).decode([String].self)
      let query = try #require(testCase["query"]?.stringValue)
      #expect(
        RecentSearches.removeRecentSearch(recent, query: query)
          == (try #require(testCase["expect"]).decode([String].self)), caseName(testCase))
    }
  }
}
