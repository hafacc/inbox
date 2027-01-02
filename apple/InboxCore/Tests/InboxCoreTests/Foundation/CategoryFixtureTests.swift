import Foundation
import Testing

@testable import InboxCore

@Suite struct CategoryFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("category-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  @Test func current() throws {
    for testCase in try section("current") {
      let labelIds = try #require(testCase["labelIds"]).decode([String].self)
      #expect(
        Categories.threadCategory(labelIds) == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func change() throws {
    for testCase in try section("change") {
      let labelIds = try #require(testCase["labelIds"]).decode([String].self)
      let chosen = try #require(testCase["chosen"]?.stringValue)
      let expected = try #require(testCase["expect"]).decode(LabelDelta.self)
      #expect(Categories.categoryChange(labelIds, chosen: chosen) == expected, caseName(testCase))
    }
  }

  @Test func keepListed() throws {
    for testCase in try section("keepListed") {
      let ids = try #require(testCase["ids"]).decode([String].self)
      let dates = try #require(testCase["dates"]).decode([String: Int64].self)
      let id = try #require(testCase["id"]?.stringValue)
      let expected = try #require(testCase["expect"]).decode([String].self)
      #expect(
        Categories.keepListed(ids, id: id, dateOf: { key in dates[key] }) == expected,
        caseName(testCase))
    }
  }

  @Test func everyCategoryHasAKnownIconAndATone() {
    let known = Set(LabelPrefsRules.labelIcons.map(\.id))
    for id in Categories.categoryIds {
      #expect(known.contains(Categories.categoryChoiceIcons[id] ?? ""), Comment(rawValue: id))
      #expect(Categories.categoryChoiceTones[id] != nil, Comment(rawValue: id))
    }
  }
}
