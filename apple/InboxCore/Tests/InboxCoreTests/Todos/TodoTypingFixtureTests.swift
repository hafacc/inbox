import Foundation
import Testing

@testable import InboxCore

@Suite struct TodoTypingFixtureTests {
  let fixtures: JSONValue
  let base: JSONValue
  let zone: TimeZone

  init() throws {
    fixtures = try fixture("todo-typing-fixtures.json")
    base = try #require(fixtures["base"])
    zone = try #require(fixtures["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
  }

  private func todos(_ value: JSONValue?) throws -> [Todo] {
    try (value?.arrayValue ?? []).map { partial in try fixtureTodo(base, partial) }
  }

  @Test func typing() throws {
    for testCase in try fixtureCases(fixtures, "typing") {
      let typing = try #require(testCase["typing"]).decode([String: String].self)
      let now = try #require(testCase["now"]?.int64Value)
      #expect(
        try TodoTyping.withTyping(
          todos(testCase["stored"]), typing: typing, now: now, timeZone: zone)
          == todos(testCase["out"]),
        caseName(testCase))
    }
  }

  @Test func undo() throws {
    for testCase in try fixtureCases(fixtures, "undo") {
      let current = try #require(testCase["current"])
      let now = try #require(testCase["now"]?.int64Value)
      let undone = TodoTyping.undoneTodo(
        try fixtureTodo(base, testCase["before"]),
        current: current.isNull ? nil : try fixtureTodo(base, current), now: now, timeZone: zone)
      #expect(try undone == fixtureTodo(base, testCase["out"]), caseName(testCase))
    }
  }

  @Test func ended() throws {
    for testCase in try fixtureCases(fixtures, "ended") {
      let now = try #require(testCase["now"]?.int64Value)
      let ended = TodoTyping.todoEditEnded(
        try fixtureTodo(base, testCase["todo"]), startText: testCase["startText"]?.stringValue,
        now: now, timeZone: zone)
      #expect(try ended == fixtureTodo(base, testCase["out"]), caseName(testCase))
    }
  }
}
