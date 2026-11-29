import Foundation
import Testing

@testable import InboxCore

@Suite struct TagCompleteFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("tag-complete-fixtures.json")
  }

  @Test func typing() throws {
    for testCase in try fixtureCases(cases, "typing") {
      let typed = Tags.typingTag(
        try #require(testCase["in"]?.stringValue), caret: try #require(testCase["caret"]?.intValue))
      let out = testCase["out"]?.arrayValue
      #expect(typed?.start == out?.first?.intValue, caseName(testCase))
      #expect(typed?.prefix == out?.last?.stringValue, caseName(testCase))
    }
  }

  @Test func suggest() throws {
    for testCase in try fixtureCases(cases, "suggest") {
      let suggested = Tags.suggestTags(
        Tags.tagUses(try taggedTexts(testCase["todos"])),
        ownText: try #require(testCase["own"]?.stringValue),
        prefix: try #require(testCase["prefix"]?.stringValue),
        limit: testCase["limit"]?.intValue ?? 5, recent: try tagRecord(testCase["recent"]))
      #expect(
        suggested == (try #require(testCase["out"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func gained() throws {
    for testCase in try fixtureCases(cases, "gained") {
      let gained = Tags.gainedTags(
        try #require(testCase["before"]?.stringValue),
        try #require(testCase["after"]?.stringValue))
      #expect(gained == (try #require(testCase["out"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func record() throws {
    for testCase in try fixtureCases(cases, "record") {
      let change = Tags.recordTags(
        try tagRecord(testCase["record"]),
        names: try #require(testCase["names"]).decode([String].self),
        limit: testCase["limit"]?.intValue ?? Tags.tagRecordLimit)
      #expect(
        change.set == (try #require(testCase["set"]).decode([String].self)), caseName(testCase))
      #expect(
        change.drop == (try #require(testCase["drop"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func complete() throws {
    for testCase in try fixtureCases(cases, "complete") {
      let text = try #require(testCase["in"]?.stringValue)
      let caret = try #require(testCase["caret"]?.intValue)
      let typed = try #require(Tags.typingTag(text, caret: caret), caseName(testCase))
      let done = Tags.completeTag(
        text, typed: typed, caret: caret, name: try #require(testCase["pick"]?.stringValue))
      #expect(done.text == testCase["out"]?.stringValue, caseName(testCase))
      #expect(done.caret == testCase["outCaret"]?.intValue, caseName(testCase))
    }
  }
}
