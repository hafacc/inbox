import Foundation
import Testing

@testable import InboxCore

@Suite struct SearchScopeFixtureTests {
  let fixtures: JSONValue
  let base: JSONValue
  let zone: TimeZone
  let index: LabelTags<TagLabel>

  init() throws {
    fixtures = try fixture("search-scope-fixtures.json")
    base = try #require(fixtures["base"])
    zone = try #require(fixtures["zone"]?.stringValue.flatMap(TimeZone.init(identifier:)))
    index = TagIndex.labelTags(try fixtureLabels(fixtures["labels"]))
  }

  @Test func scope() throws {
    for testCase in try fixtureCases(fixtures, "scope") {
      let query = try #require(testCase["query"]?.stringValue)
      let expected = try #require(testCase["expect"]).decode(SearchScope.self)
      #expect(SearchScopeRules.searchScope(query) == expected, caseName(testCase))
    }
  }

  @Test func todos() throws {
    for testCase in try fixtureCases(fixtures, "todos") {
      let query = try #require(testCase["query"]?.stringValue)
      let now = try #require(testCase["now"]?.int64Value)
      let todos = try (testCase["todos"]?.arrayValue ?? []).map { partial in
        try fixtureTodo(base, partial)
      }
      let expected = try #require(testCase["ids"]).decode([String].self)
      let found = SearchScopeRules.searchTodos(
        todos, query: query, now: now, labels: index, timeZone: zone)
      #expect(found.map(\.id) == expected, caseName(testCase))
    }
  }

  @Test func emailTodos() throws {
    for testCase in try fixtureCases(fixtures, "emailTodos") {
      let query = try #require(testCase["query"]?.stringValue)
      let todos = try (testCase["todos"]?.arrayValue ?? []).map { value in
        let threadId = try #require(value["threadId"]?.stringValue)
        let text = try #require(value["text"]?.stringValue)
        return LinkedTodos.newEmailTodo(threadId: threadId, text: text, now: 0)
      }
      let expected = try #require(testCase["threadIds"]).decode([String].self)
      #expect(
        SearchScopeRules.searchEmailTodos(todos, query: query, labels: index) == expected,
        caseName(testCase))
    }
  }

  @Test func tags() throws {
    for testCase in try fixtureCases(fixtures, "tags") {
      let query = try #require(testCase["query"]?.stringValue)
      #expect(
        SearchScopeRules.searchTagTerms(query, labels: index) == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }
}

@Suite struct SearchTodosOnlyTests {
  @Test func onlyIsTodoAsksForTodosAlone() {
    #expect(SearchScopeRules.todosOnly("is:todo"))
    #expect(SearchScopeRules.todosOnly("is:todo groceries"))
    #expect(!SearchScopeRules.todosOnly("-is:todo"))
    #expect(!SearchScopeRules.todosOnly("from:maya"))
  }
}

@Suite struct SearchOpensOutboxTests {
  @Test func onlyInOutboxOpensTheOutbox() {
    #expect(SearchScopeRules.opensOutbox("in:outbox"))
    #expect(SearchScopeRules.opensOutbox("in:Outbox from:maya"))
    #expect(!SearchScopeRules.opensOutbox("-in:outbox"))
    #expect(!SearchScopeRules.opensOutbox("in:inbox"))
    #expect(!SearchScopeRules.opensOutbox("outbox"))
  }
}
