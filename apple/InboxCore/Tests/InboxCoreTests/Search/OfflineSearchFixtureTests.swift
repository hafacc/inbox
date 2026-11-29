import Foundation
import Testing

@testable import InboxCore

@Suite struct OfflineSearchFixtureTests {
  let cases: JSONValue
  let labels = [
    NamedLabel(id: "Label_1", name: "Home Stuff"), NamedLabel(id: "Label_2", name: "Work/Projects"),
  ]

  init() throws {
    cases = try fixture("offline-search-fixtures.json")
  }

  @Test func terms() throws {
    for testCase in try fixtureCases(cases, "terms") {
      let free = try #require(testCase["free"]?.stringValue)
      #expect(
        OfflineSearch.freeTerms(free) == (try #require(testCase["expect"]).decode(FreeTerms.self)),
        caseName(testCase))
    }
  }

  @Test func match() throws {
    for testCase in try fixtureCases(cases, "match") {
      let thread = try #require(testCase["thread"]).decode(OfflineThread.self)
      let caseLabels = try testCase["labels"]?.decode([NamedLabel].self) ?? labels
      let matches = { (query: String) in
        let parsed = Search.parseQuery(query, cursor: nil)
        return OfflineSearch.matchesOffline(
          thread, chips: parsed.chips, terms: OfflineSearch.freeTerms(parsed.free),
          labels: caseLabels)
      }
      let expected = try #require(testCase["expect"]).decode([String].self)
      let rejected = try #require(testCase["reject"]).decode([String].self)
      #expect(expected.filter { query in !matches(query) } == [], caseName(testCase))
      #expect(rejected.filter(matches) == [], caseName(testCase))
    }
  }
}
