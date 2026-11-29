import Foundation
import Testing

@testable import InboxCore

@Suite struct FocusFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("focus-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  // a section as the fixtures write it: a key and raw entries.
  private struct FixtureSection {
    let key: String
    var entries: [JSONValue]
  }

  private func strings(_ value: JSONValue?) -> [String] {
    value?.arrayValue?.compactMap(\.stringValue) ?? []
  }

  private func entryOf(_ entry: JSONValue) -> FocusEntry {
    if entry["bundle"] != nil {
      return .bundle(threadIds: strings(entry["threads"]))
    } else if entry["todo"] != nil {
      return .todo(pinned: entry["pinned"]?.boolValue ?? false)
    } else {
      return .thread(id: entry["id"]?.stringValue ?? "", labelIds: strings(entry["labels"]))
    }
  }

  private func entryName(_ entry: JSONValue) -> String {
    if let bundle = entry["bundle"]?.stringValue {
      return bundle
    } else if let todo = entry["todo"]?.stringValue {
      return "todo:\(todo)"
    } else {
      return entry["id"]?.stringValue ?? ""
    }
  }

  @Test func mark() throws {
    for testCase in try section("mark") {
      let got = Focus.importantChange(
        try #require(testCase["labelIds"]).decode([String].self),
        important: try #require(testCase["important"]?.boolValue as Bool?))
      #expect(
        got == (try #require(testCase["expect"]).decode(ImportantChange.self)),
        caseName(testCase))
    }
  }

  @Test func sections() throws {
    for testCase in try section("sections") {
      let sections = (testCase["sections"]?.arrayValue ?? []).map { raw in
        FixtureSection(
          key: raw["key"]?.stringValue ?? "", entries: raw["entries"]?.arrayValue ?? [])
      }
      let heldPins = try (testCase["heldPins"] ?? .object([:])).decode([String: Bool].self)
      let result = Focus.focusSections(
        sections, entries: \.entries, entryOf: entryOf, openId: testCase["openId"]?.stringValue,
        heldPins: heldPins)
      let expected = try #require(testCase["expect"])
      let expectedSections = expected["sections"]?.arrayValue ?? []
      #expect(
        result.sections.map(\.key) == expectedSections.map { raw in raw["key"]?.stringValue ?? "" },
        caseName(testCase))
      #expect(
        result.sections.map { section in section.entries.map(entryName) }
          == expectedSections.map { raw in strings(raw["entries"]) },
        caseName(testCase))
      #expect(result.hidden == expected["hidden"]?.intValue, caseName(testCase))
    }
  }

  @Test func query() throws {
    for testCase in try section("query") {
      #expect(
        Focus.focusQuery(try #require(testCase["query"]?.stringValue))
          == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }
}
