import Foundation
import Testing

@testable import InboxCore

@Suite struct LinkedTodoFixtureTests {
  let fixtures: JSONValue
  let base: JSONValue

  init() throws {
    fixtures = try fixture("linked-todo-fixtures.json")
    base = try #require(fixtures["base"])
  }

  private func todo(_ partial: JSONValue?) throws -> EmailTodo {
    try merged(base, partial).decode(EmailTodo.self)
  }

  // the fields of `subject` that `expected` names, as `picked` in linked.spec.ts.
  private func picked(_ subject: EmailTodo, _ expected: JSONValue?) throws -> JSONValue {
    let whole = try todoJSON(subject).objectValue ?? [:]
    let keys = expected?.objectValue?.keys ?? [:].keys
    return .object(whole.filter { key, _ in keys.contains(key) })
  }

  private func byThread(_ testCase: JSONValue) throws -> [String: EmailTodo] {
    LinkedTodos.emailTodosByThread(try (testCase["todos"]?.arrayValue ?? []).map(todo))
  }

  @Test func read() throws {
    for testCase in try fixtureCases(fixtures, "read") {
      let data = try #require(testCase["data"]?.objectValue)
      #expect(
        LinkedTodos.isEmailTodoDoc(data) == testCase["email"]?.boolValue, caseName(testCase))
      if let expected = testCase["todo"] {
        let id = try #require(testCase["id"]?.stringValue)
        let now = testCase["now"]?.int64Value ?? 0
        #expect(
          try LinkedTodos.readEmailTodo(id: id, data: data, now: now)
            == expected.decode(EmailTodo.self),
          caseName(testCase))
      }
    }
  }

  @Test func fields() throws {
    for testCase in try fixtureCases(fixtures, "fields") {
      let threadId = try #require(testCase["threadId"]?.stringValue)
      let text = try #require(testCase["text"]?.stringValue)
      let now = try #require(testCase["now"]?.int64Value)
      let fields = LinkedTodos.emailTodoFields(
        LinkedTodos.newEmailTodo(threadId: threadId, text: text, now: now))
      #expect(try todoJSON(fields) == testCase["fields"], caseName(testCase))
      #expect(JSONValue.object(fields.data) == testCase["fields"], caseName(testCase))
    }
  }

  @Test func text() throws {
    for testCase in try fixtureCases(fixtures, "text") {
      let text = try #require(testCase["text"]?.stringValue)
      let changed = LinkedTodos.withEmailTodoText(try todo(testCase["todo"]), text: text)
      #expect(try picked(changed, testCase["out"]) == testCase["out"], caseName(testCase))
    }
  }

  @Test func ended() throws {
    for testCase in try fixtureCases(fixtures, "ended") {
      let now = try #require(testCase["now"]?.int64Value)
      let ended = LinkedTodos.emailTodoEditEnded(
        try todo(testCase["todo"]), startText: testCase["startText"]?.stringValue, now: now)
      #expect(try picked(ended, testCase["out"]) == testCase["out"], caseName(testCase))
    }
  }

  @Test func delete() throws {
    for testCase in try fixtureCases(fixtures, "delete") {
      let now = try #require(testCase["now"]?.int64Value)
      let deleted = LinkedTodos.withEmailTodoDeleted(try todo(testCase["todo"]), now: now)
      #expect(try picked(deleted, testCase["out"]) == testCase["out"], caseName(testCase))
    }
  }

  @Test func row() throws {
    for testCase in try fixtureCases(fixtures, "row") {
      let threadIds = try #require(testCase["threadIds"]).decode([String].self)
      let found = LinkedTodos.rowEmailTodo(try byThread(testCase), threadIds: threadIds)
      #expect(found?.id == testCase["id"]?.stringValue, caseName(testCase))
    }
  }

  @Test func edit() throws {
    for testCase in try fixtureCases(fixtures, "edit") {
      let threadIds = try #require(testCase["threadIds"]).decode([String].self)
      let now = try #require(testCase["now"]?.int64Value)
      let opened = LinkedTodos.emailTodoToEdit(
        try byThread(testCase), threadIds: threadIds, now: now)
      #expect(opened.todo.id == testCase["id"]?.stringValue, caseName(testCase))
      #expect(opened.fresh == testCase["fresh"]?.boolValue, caseName(testCase))
    }
  }
}
