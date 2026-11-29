import Foundation
import Testing

@testable import InboxCore

@Suite struct RepeatFixtureTests {
  let fixtures: JSONValue

  init() throws {
    fixtures = try fixture("repeat-fixtures.json")
  }

  @Test func next() throws {
    for testCase in try fixtureCases(fixtures, "next") {
      let rule = try #require(testCase["repeat"]).decode(TodoRepeat.self)
      let after = try #require(testCase["after"]?.stringValue)
      #expect(
        TodoRepeatRules.nextOccurrence(rule, after: after) == testCase["next"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func anchor() throws {
    for testCase in try fixtureCases(fixtures, "anchor") {
      let draft = try #require(testCase["repeat"]).decode(TodoRepeatDraft.self)
      let now = try #require(testCase["now"]?.stringValue)
      #expect(
        TodoRepeatRules.anchorRepeat(draft, now: now).anchor == testCase["anchor"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func text() throws {
    for testCase in try fixtureCases(fixtures, "text") {
      let rule = try #require(testCase["repeat"]).decode(TodoRepeat.self)
      let expected = testCase["text"]?.stringValue
      #expect(TodoRepeatRules.repeatText(rule) == expected, "\(expected ?? "?")")
    }
  }

  @Test func read() throws {
    for testCase in try fixtureCases(fixtures, "read") {
      let out = try #require(testCase["out"])
      let expected = out.isNull ? nil : try out.decode(TodoRepeat.self)
      #expect(TodoRepeatRules.readRepeat(testCase["in"]) == expected, caseName(testCase))
      if let expected {
        #expect(expected.data == out, caseName(testCase))
      }
    }
  }
}
