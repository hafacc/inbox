import Foundation
import Testing

@testable import InboxCore

@Suite struct TodoPageFixtureTests {
  let fixtures: JSONValue

  init() throws {
    fixtures = try fixture("todo-page-fixtures.json")
  }

  @Test func pageSize() {
    #expect(TodoPages.pageSize == fixtures["pageSize"]?.intValue)
  }

  @Test func limits() throws {
    for testCase in try fixtureCases(fixtures, "limits") {
      let pages = try #require(testCase["pages"]?.intValue)
      #expect(TodoPages.todoLimit(pages) == testCase["limit"]?.intValue, "\(pages) pages")
    }
  }

  @Test func pages() throws {
    for testCase in try fixtureCases(fixtures, "pages") {
      let count = try #require(testCase["count"]?.intValue)
      let pages = try #require(testCase["pages"]?.intValue)
      let todos = (0..<count).map { index in
        TodoRules.newTodo(id: "t\(index)", text: "t\(index)", now: 0)
      }
      let page = TodoPages.pageTodos(todos, limit: TodoPages.todoLimit(pages))
      #expect(page.shown.count == testCase["shown"]?.intValue, caseName(testCase))
      #expect(page.hidden == testCase["hidden"]?.intValue, caseName(testCase))
    }
  }

  @Test func loaded() throws {
    for testCase in try fixtureCases(fixtures, "loaded") {
      let todos = try (testCase["todos"]?.arrayValue ?? []).map(newFixtureTodo)
      let oldestShown = try #require(testCase["oldestShown"]?.int64Value)
      let more = testCase["more"]?.boolValue == true
      let expected = try #require(testCase["expect"]).decode([String].self)
      #expect(
        TodoPages.todosLoaded(todos, oldestShown: oldestShown, more: more, timeZone: newYork)
          .map(\.id) == expected,
        caseName(testCase))
    }
  }

  @Test func limitBuckets() {
    let bucket = { (label: String, ids: [String]) in
      TodoBucket(
        label: label, todos: ids.map { id in TodoRules.newTodo(id: id, text: id, now: 0) },
        pinned: false, floor: nil, ceiling: nil)
    }
    let buckets = [bucket("Today", ["a", "b"]), bucket("Older", ["c", "d"])]
    let cut = TodoPages.limitBuckets(buckets, limit: 3)
    #expect(cut.map(\.label) == ["Today", "Older"])
    #expect(cut.map { shown in shown.todos.map(\.id) } == [["a", "b"], ["c"]])
    #expect(TodoPages.limitBuckets(buckets, limit: 10) == buckets)
  }
}
