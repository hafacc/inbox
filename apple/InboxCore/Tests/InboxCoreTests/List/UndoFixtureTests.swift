import Foundation
import Testing

@testable import InboxCore

@Suite struct UndoFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("undo-fixtures.json")
  }

  private struct Item: Identifiable, Hashable, Decodable {
    let id: String
    let labelIds: [String]
  }

  private func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
  }

  private func kind(_ value: JSONValue?) throws -> UndoKind {
    try #require(UndoKind(rawValue: value?.stringValue ?? ""))
  }

  @Test func labels() throws {
    for testCase in try fixtureCases(cases, "labels") {
      #expect(
        Undo.undoLabels(try kind(testCase["kind"]), touched: strings(testCase["touched"]))
          == strings(testCase["expect"]), caseName(testCase))
    }
  }

  @Test func change() throws {
    for testCase in try fixtureCases(cases, "change") {
      let change = Undo.undoChange(
        before: strings(testCase["before"]), current: strings(testCase["current"]),
        restore: strings(testCase["restore"]))
      #expect(
        change == (try #require(testCase["expect"]).decode(UndoChange.self)), caseName(testCase))
    }
  }

  @Test func snooze() throws {
    let snooze = try #require(cases["snooze"]?.objectValue)
    #expect(snooze.count == UndoKind.allCases.count)
    for (name, want) in snooze {
      let kind = try #require(UndoKind(rawValue: name))
      #expect(Undo.restoresSnooze(kind) == want.boolValue, Comment(rawValue: name))
    }
  }

  @Test func merge() throws {
    for testCase in try fixtureCases(cases, "merge") {
      let earlier = try #require(testCase["earlier"]).decode([Item].self)
      let later = try #require(testCase["later"]).decode([Item].self)
      let want = try #require(testCase["expect"]).decode([Item].self)
      #expect(Undo.mergeUndoItems(earlier, later) == want, caseName(testCase))
    }
  }

  @Test func text() throws {
    for testCase in try fixtureCases(cases, "text") {
      let text = Undo.undoText(
        try kind(testCase["kind"]), count: try #require(testCase["count"]?.intValue),
        pinned: testCase["pinned"]?.boolValue ?? false)
      #expect(text == testCase["expect"]?.stringValue, Comment(rawValue: text))
    }
  }
}
