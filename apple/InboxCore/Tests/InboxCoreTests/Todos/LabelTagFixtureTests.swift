import Foundation
import Testing

@testable import InboxCore

private struct ListedTodo: TodoTextHolder, Decodable {
  let id: String
  let text: String
}

/// the sections of `label-tag-fixtures.json` that `label-tags.ts` adds: rename, list, unlabeled,
/// threads, filter and choose.
@Suite struct LabelTagFixtureTests {
  let fixtures: JSONValue
  let labels: [TagLabel]
  let index: LabelTags<TagLabel>

  init() throws {
    fixtures = try fixture("label-tag-fixtures.json")
    labels = try fixtureLabels(fixtures["labels"])
    index = TagIndex.labelTags(labels)
  }

  private func viewFilter(_ value: JSONValue?) throws -> ViewFilter {
    let snoozed = try #require(value?["snoozed"]?.stringValue.flatMap(SnoozedRule.init))
    let inbox = try #require(value?["inbox"]?.stringValue.flatMap(InboxRule.init))
    return ViewFilter(
      requires: try #require(value?["requires"]).decode([String].self),
      excludes: try #require(value?["excludes"]).decode([String].self), snoozed: snoozed,
      inbox: inbox)
  }

  @Test func rename() throws {
    for testCase in try fixtureCases(fixtures, "rename") {
      let renamed = LabelTagRules.renameTags(
        try #require(testCase["in"]?.stringValue),
        oldName: try #require(testCase["from"]?.stringValue),
        newName: try #require(testCase["to"]?.stringValue))
      #expect(renamed == testCase["out"]?.stringValue, caseName(testCase))
    }
  }

  @Test func list() throws {
    for testCase in try fixtureCases(fixtures, "list") {
      let todos = try #require(testCase["todos"]).decode([ListedTodo].self)
      let labelId = try #require(testCase["labelId"]?.stringValue)
      let expected = try #require(testCase["ids"]).decode([String].self)
      #expect(
        LabelTagRules.labelTodos(todos, labelId: labelId, index: index).map(\.id) == expected,
        caseName(testCase))
    }
  }

  @Test func unlabeled() throws {
    for testCase in try fixtureCases(fixtures, "unlabeled") {
      let texts = try #require(testCase["texts"]).decode([String].self)
      let expected = try #require(testCase["out"]).decode([UnlabeledTag].self)
      #expect(
        LabelTagRules.unlabeledTags(texts, labels: labels) == expected, caseName(testCase))
    }
  }

  @Test func threads() throws {
    for testCase in try fixtureCases(fixtures, "threads") {
      let threadIds = try #require(testCase["threadIds"]).decode([String].self)
      let listed = try #require(testCase["listed"]).decode([String].self)
      let expected = try #require(testCase["ids"]).decode([String].self)
      #expect(
        LabelTagRules.taggedThreadIds(threadIds, listed: listed) == expected, caseName(testCase))
    }
  }

  @Test func filter() throws {
    for testCase in try fixtureCases(fixtures, "filter") {
      let filter = try viewFilter(testCase["filter"])
      #expect(
        LabelTagRules.taggedFilter(filter, index: index) == (try viewFilter(testCase["out"])),
        caseName(testCase))
    }
  }

  @Test func choose() throws {
    for testCase in try fixtureCases(fixtures, "choose") {
      let texts = try #require(testCase["texts"]).decode([String].self)
      let labelName = try #require(testCase["label"]?.stringValue)
      let todos = texts.enumerated().map { position, text in (id: "t\(position)", text: text) }
      let choice = LabelTagRules.labelTagChoice(todos, labelName: labelName)
      let edited = Dictionary(
        uniqueKeysWithValues: choice.edits.map { edit in (edit.id, edit.text) })
      let out = todos.map { todo in edited[todo.id] ?? todo.text }
      #expect(choice.state.rawValue == testCase["state"]?.stringValue, caseName(testCase))
      #expect(out == (try #require(testCase["out"]).decode([String].self)), caseName(testCase))
      #expect(
        choice.untaggable == (testCase["untaggable"]?.boolValue ?? false), caseName(testCase))
      #expect(
        choice.edits.allSatisfy { edit in
          edit.text != todos.first { todo in todo.id == edit.id }?.text
        },
        caseName(testCase))
    }
  }
}
