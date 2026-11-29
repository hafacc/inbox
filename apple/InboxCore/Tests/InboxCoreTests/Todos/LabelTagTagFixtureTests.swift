import Foundation
import Testing

@testable import InboxCore

/// the sections of `label-tag-fixtures.json` that read tags against labels through the tag index:
/// keys, carried, color and suggest.
@Suite struct LabelTagTagFixtureTests {
  let fixtures: JSONValue
  let index: LabelTags<TagLabel>

  init() throws {
    fixtures = try fixture("label-tag-fixtures.json")
    index = TagIndex.labelTags(try fixtureLabels(fixtures["labels"]))
  }

  @Test func keys() throws {
    for testCase in try fixtureCases(fixtures, "keys") {
      let name = try #require(testCase["in"]?.stringValue)
      #expect(Tags.tagKey(name) == testCase["key"]?.stringValue, caseName(testCase))
      #expect(TagIndex.labelTag(name) == testCase["tag"]?.stringValue, caseName(testCase))
    }
  }

  @Test func carried() throws {
    for testCase in try fixtureCases(fixtures, "carried") {
      let text = try #require(testCase["text"]?.stringValue)
      let expected = try #require(testCase["ids"]).decode([String].self)
      #expect(TagIndex.todoLabelIds(text, index: index) == expected, caseName(testCase))
    }
  }

  @Test func color() throws {
    for testCase in try fixtureCases(fixtures, "color") {
      let tag = try #require(testCase["tag"]?.stringValue)
      #expect(
        TagIndex.tagLabel(index, name: tag)?.id == testCase["id"]?.stringValue, caseName(testCase))
    }
  }

  @Test func suggest() throws {
    for testCase in try fixtureCases(fixtures, "suggest") {
      let suggested = Tags.suggestTags(
        Tags.tagUses(try taggedTexts(testCase["todos"])),
        ownText: try #require(testCase["own"]?.stringValue),
        prefix: try #require(testCase["prefix"]?.stringValue),
        limit: testCase["limit"]?.intValue ?? 5, offered: TagIndex.labelTagNames(index),
        recent: try tagRecord(testCase["recent"]))
      #expect(
        suggested == (try #require(testCase["out"]).decode([String].self)), caseName(testCase))
    }
  }
}
