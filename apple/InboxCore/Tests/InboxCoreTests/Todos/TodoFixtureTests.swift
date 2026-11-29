import Foundation
import Testing

@testable import InboxCore

@Suite struct TodoFixtureTests {
  let fixtures: JSONValue
  let base: JSONValue
  let zone: TimeZone

  init() throws {
    fixtures = try fixture("todo-fixtures.json")
    base = try #require(fixtures["base"])
    zone = try #require(fixtures["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
  }

  @Test func read() throws {
    for testCase in try fixtureCases(fixtures, "read") {
      let id = try #require(testCase["id"]?.stringValue)
      let data = try #require(testCase["data"]?.objectValue)
      let now = try #require(testCase["now"]?.int64Value)
      let expected = try #require(testCase["todo"]).decode(Todo.self)
      #expect(TodoRules.readTodo(id: id, data: data, now: now) == expected, caseName(testCase))
    }
  }

  @Test func fields() throws {
    for testCase in try fixtureCases(fixtures, "fields") {
      let todo = try fixtureTodo(base, testCase["todo"])
      let expected = try #require(testCase["fields"])
      #expect(try todoJSON(TodoRules.todoFields(todo)) == expected, caseName(testCase))
      #expect(JSONValue.object(todo.fields.data) == expected, caseName(testCase))
    }
  }

  @Test func filters() throws {
    for testCase in try fixtureCases(fixtures, "filters") {
      let todo = try fixtureTodo(base, testCase["todo"])
      let now = try #require(testCase["now"]?.int64Value)
      let expected = try #require(testCase["filters"]).decode([String].self)
      let shown = TodoFilter.allCases.filter { filter in
        TodoRules.matchesFilter(todo, filter, now: now, timeZone: zone)
      }
      #expect(shown.map(\.rawValue) == expected, caseName(testCase))
    }
  }

  @Test func keys() throws {
    for testCase in try fixtureCases(fixtures, "keys") {
      let todo = try fixtureTodo(base, testCase["todo"])
      #expect(TodoRules.ownKey(todo) == testCase["ownKey"]?.stringValue, caseName(testCase))
      #expect(
        TodoRules.activeKey(todo, timeZone: zone) == testCase["activeKey"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func sort() throws {
    for testCase in try fixtureCases(fixtures, "sort") {
      let filter = try #require(
        testCase["filter"]?.stringValue.flatMap(TodoFilter.init(rawValue:)))
      let todos = try (testCase["todos"]?.arrayValue ?? []).map { partial in
        try fixtureTodo(base, partial)
      }
      let expected = try #require(testCase["ids"]).decode([String].self)
      #expect(
        TodoRules.sortForFilter(todos, filter, timeZone: zone).map(\.id) == expected,
        caseName(testCase))
    }
  }

  private func edited(_ testCase: JSONValue) throws -> (out: Todo, spawned: Todo??) {
    let before = try fixtureTodo(base, testCase["todo"])
    let now = try #require(testCase["now"]?.int64Value)
    switch testCase["edit"]?.stringValue {
    case "text":
      let text = testCase["text"]?.stringValue ?? ""
      return (TodoRules.withText(before, text: text, now: now, timeZone: zone), .none)
    case "snooze":
      let until = testCase["until"]?.int64Value ?? 0
      return (TodoRules.withSnoozed(before, until: until, now: now, timeZone: zone), .none)
    case "pin":
      return (TodoRules.withPinToggled(before, now: now, timeZone: zone), .none)
    case "done":
      let newId = testCase["newId"]?.stringValue ?? ""
      let completion = TodoRules.withDone(before, now: now, newId: newId, timeZone: zone)
      return (completion.done, .some(completion.spawned))
    case "reactivate":
      return (TodoRules.withReactivated(before, now: now, timeZone: zone), .none)
    case "repeat":
      let draft = try #require(testCase["draft"]).decode(TodoRepeatDraft.self)
      return (TodoRules.withRepeat(before, draft: draft, now: now, timeZone: zone), .none)
    case "delete":
      return (TodoRules.withDeleted(before, now: now), .none)
    default:
      Issue.record(caseName(testCase))
      return (before, .none)
    }
  }

  @Test func edits() throws {
    for testCase in try fixtureCases(fixtures, "edits") {
      let (out, spawned) = try edited(testCase)
      #expect(try out == fixtureTodo(base, testCase["out"]), caseName(testCase))
      guard let expectedSpawned = testCase["spawned"] else { continue }
      let expected = expectedSpawned.isNull ? nil : try fixtureTodo(base, expectedSpawned)
      #expect(spawned == .some(expected), caseName(testCase))
    }
  }

  @Test func listDates() throws {
    for testCase in try fixtureCases(fixtures, "listDates") {
      let todo = try fixtureTodo(base, testCase["todo"])
      #expect(
        TodoRules.todoListDate(todo, timeZone: zone) == testCase["listDate"]?.int64Value,
        caseName(testCase))
    }
  }

  @Test func roundTripsThroughCodable() throws {
    let todo = try fixtureTodo(base, nil)
    #expect(try todoJSON(todo) == base)
    #expect(try todoJSON(todo).decode(Todo.self) == todo)
  }
}
