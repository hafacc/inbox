import Foundation
import Testing

@testable import InboxCore

@Suite struct SelectionFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("selection-fixtures.json")
  }

  private func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
  }

  @Test func toggle() throws {
    for testCase in try fixtureCases(cases, "toggle") {
      let id = try #require(testCase["id"]?.stringValue)
      #expect(
        Selection.toggleSelected(strings(testCase["selected"]), id) == strings(testCase["expect"]),
        caseName(testCase))
    }
  }

  @Test func range() throws {
    for testCase in try fixtureCases(cases, "range") {
      let id = try #require(testCase["id"]?.stringValue)
      let result = Selection.selectRange(
        strings(testCase["selected"]), order: strings(testCase["order"]),
        anchor: testCase["anchor"]?.stringValue, id: id)
      #expect(result == strings(testCase["expect"]), caseName(testCase))
    }
  }

  @Test func keepShown() throws {
    for testCase in try fixtureCases(cases, "keepShown") {
      let result = Selection.keepShown(
        strings(testCase["selected"]), shown: strings(testCase["shown"]))
      #expect(result == strings(testCase["expect"]), caseName(testCase))
    }
  }

  @Test func after() throws {
    let after = try #require(cases["after"]?.objectValue)
    #expect(after.count == SetAction.allCases.count)
    for (name, want) in after {
      let action = try #require(SetAction(rawValue: name))
      #expect(
        Selection.selectionAfter(action).rawValue == want.stringValue, Comment(rawValue: name))
    }
  }

  @Test func plan() throws {
    for testCase in try fixtureCases(cases, "plan") {
      let threads = try #require(testCase["threads"]).decode([SelectedThread].self)
      let want = try #require(testCase["expect"]).decode(SelectionPlan.self)
      #expect(Selection.selectionPlan(threads) == want, caseName(testCase))
    }
  }

  @Test func label() throws {
    for testCase in try fixtureCases(cases, "label") {
      let threads = try #require(testCase["threads"]).decode([SelectedThread].self)
      let labelId = try #require(testCase["labelId"]?.stringValue)
      let want = try #require(testCase["expect"]).decode(LabelChoice.self)
      #expect(Selection.labelChoice(threads, labelId: labelId) == want, caseName(testCase))
    }
  }

  @Test func category() throws {
    for testCase in try fixtureCases(cases, "category") {
      let threads = try #require(testCase["threads"]).decode([SelectedThread].self)
      #expect(
        Selection.selectionCategory(threads) == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func todos() throws {
    for testCase in try fixtureCases(cases, "todos") {
      let threads = try #require(testCase["threads"]).decode([SelectedThread].self)
      let todos = try #require(testCase["todos"]).decode([SelectedTodo].self)
      let want = try #require(testCase["expect"]).decode(TodoSelectionPlan.self)
      #expect(Selection.todoSelectionPlan(threads, todos: todos) == want, caseName(testCase))
    }
  }

  @Test func all() throws {
    for testCase in try fixtureCases(cases, "all") {
      let selected = strings(testCase["selected"])
      let shown = strings(testCase["shown"])
      #expect(
        Selection.allSelected(selected, shown: shown) == testCase["all"]?.boolValue,
        caseName(testCase))
      #expect(
        Selection.selectAll(selected, shown: shown) == strings(testCase["expect"]),
        caseName(testCase))
    }
  }

  @Test func bundlePick() throws {
    for testCase in try fixtureCases(cases, "bundlePick") {
      #expect(
        Selection.pickInBundle(
          strings(testCase["selected"]), bundleRows: strings(testCase["bundleRows"]),
          key: try #require(testCase["id"]?.stringValue)) == strings(testCase["expect"]),
        caseName(testCase))
    }
  }

  @Test func actions() throws {
    for testCase in try fixtureCases(cases, "actions") {
      let threads = try #require(testCase["threads"]?.intValue)
      let todos = try #require(testCase["todos"]?.intValue)
      #expect(
        Selection.selectionActions(threads: threads, todos: todos).map(\.rawValue)
          == strings(testCase["expect"]), caseName(testCase))
    }
  }

  @Test func bar() throws {
    for testCase in try fixtureCases(cases, "bar") {
      let available = try #require(testCase["available"]).decode([SelectionBarAction].self)
      let want = SelectionBar(
        bar: try #require(testCase["bar"]).decode([SelectionBarAction].self),
        more: try #require(testCase["more"]).decode([SelectionBarAction].self))
      #expect(Selection.selectionBar(available) == want, caseName(testCase))
    }
  }

  @Test func offer() throws {
    for testCase in try fixtureCases(cases, "offer") {
      let threads = try #require(testCase["threads"]).decode([SelectedThread].self)
      let todos = try #require(testCase["todos"]).decode([SelectedTodo].self)
      let bundlePins = try #require(testCase["bundlePins"]?.boolValue as Bool?)
      let want = try #require(testCase["expect"]).decode(SelectionOffer.self)
      #expect(
        Selection.selectionOffer(threads, todos: todos, bundlePins: bundlePins) == want,
        caseName(testCase))
    }
  }

  @Test func selectionLabel() throws {
    for testCase in try fixtureCases(cases, "selectionLabel") {
      let threads = try #require(testCase["threads"]).decode([SelectedThread].self)
      let texts = try #require(testCase["texts"]).decode([String].self)
      let label = try #require(testCase["label"])
      let want = try #require(testCase["expect"])
      let todos = texts.enumerated().map { position, text in (id: "t\(position)", text: text) }
      let choice = Selection.selectionLabelChoice(
        threads, todos: todos,
        label: (
          id: try #require(label["id"]?.stringValue),
          name: try #require(label["name"]?.stringValue)
        ))
      let edits = try #require(want["edits"]?.arrayValue).map { edit in
        TodoTextEdit(
          id: try #require(edit["id"]?.stringValue), text: try #require(edit["text"]?.stringValue))
      }
      #expect(
        choice
          == SelectionLabelChoice(
            state: try #require(want["state"]).decode(LabelChoiceState.self),
            add: try #require(want["add"]).decode([String].self),
            remove: try #require(want["remove"]).decode([String].self), edits: edits,
            untaggable: try #require(want["untaggable"]?.boolValue as Bool?)),
        caseName(testCase))
    }
  }
}
