import Foundation
import Testing

@testable import InboxCore

@Suite struct TodoListFixtureTests {
  let fixtures: JSONValue
  let base: JSONValue
  let zone: TimeZone

  init() throws {
    fixtures = try fixture("todo-list-fixtures.json")
    base = try #require(fixtures["base"])
    zone = try #require(fixtures["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
  }

  private func shown(_ partials: JSONValue?) throws -> [Todo] {
    let todos = try (partials?.arrayValue ?? []).map { partial in try fixtureTodo(base, partial) }
    return TodoRules.sortForFilter(todos, .active, timeZone: zone)
  }

  @Test func group() throws {
    for testCase in try fixtureCases(fixtures, "group") {
      let now = try #require(testCase["now"]?.int64Value)
      let buckets = TodoList.groupActive(try shown(testCase["todos"]), now: now, timeZone: zone)
      let actual = JSONValue.array(
        buckets.map { bucket in
          .object([
            "label": .string(bucket.label),
            "ids": .array(bucket.todos.map { todo in .string(todo.id) }),
            "pinned": .bool(bucket.pinned),
            "floor": bucket.floor.map { floor in .number(Double(floor)) } ?? .null,
            "ceiling": bucket.ceiling.map { ceiling in .number(Double(ceiling)) } ?? .null,
          ])
        })
      #expect(actual == testCase["buckets"], caseName(testCase))
    }
  }

  @Test func move() throws {
    for testCase in try fixtureCases(fixtures, "move") {
      let now = try #require(testCase["now"]?.int64Value)
      let list = try shown(testCase["todos"])
      let buckets = TodoList.groupActive(list, now: now, timeZone: zone)
      let id = try #require(testCase["id"]?.stringValue)
      let moving = try #require(list.first { todo in todo.id == id })
      let slot = try #require(testCase["slot"]).decode(TodoDropSlot.self)
      let moved = TodoList.planMove(
        moving, buckets: buckets, slot: slot, now: now, timeZone: zone)
      let out = try #require(testCase["out"])
      if out.stringValue == "same" {
        #expect(moved == moving, caseName(testCase))
      } else if out.isNull {
        #expect(moved == nil, caseName(testCase))
      } else {
        #expect(try moved == fixtureTodo(base, out), caseName(testCase))
      }
    }
  }

  @Test func held() throws {
    for testCase in try fixtureCases(fixtures, "held") {
      let result = TodoList.heldInPlace(
        try fixtureTodo(base, testCase["held"]),
        previous: try fixtureTodo(base, testCase["previous"]),
        live: try fixtureTodo(base, testCase["live"]))
      #expect(try result == fixtureTodo(base, testCase["out"]), caseName(testCase))
    }
  }

  @Test func search() throws {
    for testCase in try fixtureCases(fixtures, "search") {
      let todos = try (testCase["todos"]?.arrayValue ?? []).map { partial in
        try fixtureTodo(base, partial)
      }
      let query = try #require(testCase["query"]?.stringValue)
      let expected = try #require(testCase["ids"]).decode([String].self)
      #expect(
        TodoList.rankBySearch(todos, query: query).map(\.id) == expected, caseName(testCase))
    }
  }

  @Test func styled() throws {
    for testCase in try fixtureCases(fixtures, "styled") {
      let text = try #require(testCase["in"]?.stringValue)
      let expected = try #require(testCase["tree"]).decode([StyledNode].self)
      #expect(StyledText.styledTree(text) == expected, "\(text)")
      #expect(try todoJSON(StyledText.styledTree(text)) == testCase["tree"], "\(text)")
    }
  }

  @Test func plain() throws {
    for testCase in try fixtureCases(fixtures, "plain") {
      let text = try #require(testCase["in"]?.stringValue)
      #expect(StyledText.styledPlain(text) == testCase["out"]?.stringValue, "\(text)")
      #expect(StyledText.plainPieces(text) == (try plainPieces(testCase["pieces"])), "\(text)")
    }
  }
}
