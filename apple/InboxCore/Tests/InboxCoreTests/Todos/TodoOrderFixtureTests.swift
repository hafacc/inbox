import Foundation
import Testing

@testable import InboxCore

@Suite struct TodoOrderFixtureTests {
  @Test func order() throws {
    let fixtures = try fixture("todo-order-fixtures.json")
    let base = try #require(fixtures["base"])
    let zone = try #require(fixtures["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
    for testCase in try fixtureCases(fixtures, "order") {
      let todos = try (testCase["todos"]?.arrayValue ?? []).map { partial in
        try fixtureTodo(base, partial)
      }
      let expected = try #require(testCase["ids"]).decode([String].self)
      #expect(
        TodoRules.newestTodosFirst(todos, timeZone: zone).map(\.id) == expected,
        caseName(testCase))
      #expect(
        TodoRules.newestTodosFirst(todos.reversed(), timeZone: zone).map(\.id) == expected,
        caseName(testCase))
    }
  }
}
