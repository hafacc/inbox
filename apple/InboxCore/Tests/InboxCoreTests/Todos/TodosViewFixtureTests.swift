import Foundation
import Testing

@testable import InboxCore

@Suite struct TodosViewFixtureTests {
  let fixtures: JSONValue
  let zone: TimeZone

  init() throws {
    fixtures = try fixture("todos-view-fixtures.json")
    zone = try #require(fixtures["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
  }

  private func email(_ value: JSONValue) throws -> TodosViewEmail<String> {
    let threadId = try #require(value["threadId"]?.stringValue)
    return TodosViewEmail(
      email: threadId,
      todo: LinkedTodos.newEmailTodo(threadId: threadId, text: threadId, now: 0),
      inbox: value["inbox"]?.boolValue == true,
      snoozed: value["snoozed"]?.boolValue == true,
      pinned: value["pinned"]?.boolValue == true,
      sortDate: try #require(value["sortDate"]?.int64Value),
      held: try value["held"].map { held in try held.decode(TodosViewPlace.self) })
  }

  private func headings(_ buckets: [TodosViewBucket<String>]) -> JSONValue {
    .array(
      buckets.map { bucket in
        .object([
          "label": .string(bucket.label),
          "rows": .array(
            bucket.entries.map { entry in
              switch entry {
              case .todo(let todo): .string("todo:\(todo.id)")
              case .email(let email, _): .string("email:\(email)")
              }
            }),
        ])
      })
  }

  @Test func cases() throws {
    let now = try #require(fixtures["now"]?.int64Value)
    for testCase in try fixtureCases(fixtures, "cases") {
      let todos = try (testCase["todos"]?.arrayValue ?? []).map(newFixtureTodo)
      let emails = try (testCase["emails"]?.arrayValue ?? []).map(email)
      let buckets = TodosView.todosView(todos, emails: emails, now: now, timeZone: zone)
      #expect(headings(buckets) == testCase["expect"], caseName(testCase))
      #expect(
        TodosView.todosViewCount(buckets) == testCase["count"]?.intValue, caseName(testCase))
      if let limit = testCase["limit"]?.intValue {
        #expect(
          headings(TodosView.limitTodosView(buckets, limit: limit))
            == (testCase["limited"] ?? .array([])),
          caseName(testCase))
      }
    }
  }

  @Test func places() throws {
    for testCase in try fixtureCases(fixtures, "places") {
      let expected = try #require(testCase["expect"])
      let place = TodosView.todosViewPlace(try email(try #require(testCase["email"])))
      #expect(
        place == (expected.isNull ? nil : try expected.decode(TodosViewPlace.self)),
        caseName(testCase))
    }
  }
}
