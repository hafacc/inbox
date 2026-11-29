import Foundation
import Testing

@testable import InboxCore

private struct Blank: Sendable {}

private typealias State = ListState<Blank, Blank>
private typealias Event = ListEvent<Blank, Blank>

@Suite struct ListStateFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("list-state-fixtures.json")
  }

  private static func item(_ raw: JSONValue) -> LayoutItem<Blank, Blank> {
    let id = raw["id"]?.stringValue ?? ""
    if raw["kind"]?.stringValue == "todo" {
      return .todo(LayoutTodo(id: id, data: Blank()))
    } else {
      return .thread(LayoutThread(id: id, data: Blank()))
    }
  }

  private static func entry(_ raw: JSONValue) -> LayoutEntry<Blank, Blank> {
    let id = raw["id"]?.stringValue ?? ""
    switch raw["kind"]?.stringValue {
    case "thread":
      return .thread(LayoutThread(id: id, data: Blank()))
    case "todo":
      return .todo(LayoutTodo(id: id, data: Blank()))
    default:
      let items =
        raw["items"]?.arrayValue?.map(item)
        ?? (raw["threads"]?.arrayValue ?? []).map { thread in
          .thread(LayoutThread(id: thread["id"]?.stringValue ?? "", data: Blank()))
        }
      return .bundle(
        LayoutBundle(
          labelId: raw["labelId"]?.stringValue ?? "", items: items,
          more: raw["more"]?.boolValue ?? false, loading: raw["loading"]?.boolValue ?? false))
    }
  }

  private static func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
  }

  private static func event(_ raw: JSONValue) throws -> Event {
    let key = raw["key"]?.stringValue ?? ""
    let id = raw["id"]?.stringValue ?? ""
    switch raw["type"]?.stringValue {
    case "layout":
      let sections = (raw["sections"]?.arrayValue ?? []).map { section in
        LayoutSection(
          key: section["key"]?.stringValue ?? "", title: section["title"]?.stringValue ?? "",
          doneAll: section["doneAll"]?.boolValue ?? false,
          entries: (section["entries"]?.arrayValue ?? []).map(entry))
      }
      return .layout(sections)
    case "next": return .next
    case "previous": return .previous
    case "enter": return .enter
    case "back": return .back
    case "dismiss": return .dismiss
    case "openMenu": return .openMenu(id: id)
    case "closeMenu": return .closeMenu(id: id)
    case "select": return .select
    case "command": return .command(action: raw["action"]?.stringValue ?? "")
    case "focus":
      let by = try #require(FocusSource(rawValue: raw["by"]?.stringValue ?? ""))
      return .focus(key: key, by: by)
    case "tap": return .tap(key: key)
    case "reveal": return .reveal(key: key)
    case "openThread": return .openThread(id: id)
    case "closeThread": return .closeThread
    case "closeBundle": return .closeBundle
    case "showAll": return .showAll
    case "pick": return .pick(key: key, range: raw["range"]?.boolValue ?? false)
    case "pickAll": return .pickAll
    case "clearSelection": return .clearSelection
    case "act":
      let from = try #require(ListActSource(rawValue: raw["from"]?.stringValue ?? ""))
      return .act(
        removes: strings(raw["removes"]), from: from,
        undoable: raw["undoable"]?.boolValue ?? false,
        clearSelection: raw["clearSelection"]?.boolValue ?? false)
    case "undo": return .undo
    case "undoExpired": return .undoExpired
    case "restore": return .restore(keys: strings(raw["keys"]))
    case "anchor": return .anchor(key: key, offset: raw["offset"]?.doubleValue ?? 0)
    case "reset": return .reset
    default:
      Issue.record("unknown event \(raw)")
      return .reset
    }
  }

  private static func effect(_ raw: JSONValue) throws -> ListEffect? {
    switch raw["kind"]?.stringValue {
    case nil: return nil
    case "loadMore": return .loadMore(labelId: raw["labelId"]?.stringValue ?? "")
    case "edit": return .edit(todoId: raw["todoId"]?.stringValue ?? "")
    default:
      let target = try #require(raw["target"])
      let from = try #require(ListTargetSource(rawValue: target["from"]?.stringValue ?? ""))
      return .act(
        action: raw["action"]?.stringValue ?? "",
        target: ListTarget(
          from: from, threads: strings(target["threads"]), todos: strings(target["todos"]),
          bundle: target["bundle"]?.stringValue))
    }
  }

  private func check(
    _ before: State, _ after: State, _ want: [String: JSONValue], _ comment: Comment
  ) throws {
    if let rows = want["rows"] {
      #expect(after.rows.map(\.key) == Self.strings(rows), comment)
    }
    if let focus = want["focus"] { #expect(after.focus == focus.stringValue, comment) }
    if let open = want["open"] { #expect(after.open == open.stringValue, comment) }
    if let bundle = want["bundle"] {
      #expect(after.bundle?.labelId == bundle.stringValue, comment)
    }
    if let menu = want["menu"] { #expect(after.menu == menu.stringValue, comment) }
    if let awaiting = want["awaiting"] {
      #expect(after.bundle?.awaiting == awaiting.stringValue, comment)
    }
    if let showAll = want["showAll"] {
      #expect(after.bundle?.showAll == showAll.boolValue, comment)
    }
    if let pending = want["pendingFocus"] {
      #expect(after.pendingFocus == pending.stringValue, comment)
    }
    if let selection = want["selection"] {
      #expect(after.selection == Self.strings(selection), comment)
    }
    if let removing = want["removing"] {
      #expect(after.removing.sorted() == Self.strings(removing), comment)
    }
    if let anchor = want["anchor"] {
      let expected =
        anchor.isNull
        ? nil
        : ListAnchor(
          key: anchor["key"]?.stringValue ?? "", offset: anchor["offset"]?.doubleValue ?? 0)
      #expect(after.anchor == expected, comment)
    }
    if let effect = want["effect"] {
      #expect(try after.effect == Self.effect(effect), comment)
    }
    if let revealed = want["revealed"] {
      #expect((after.reveal > before.reveal) == revealed.boolValue, comment)
    }
    if let undo = want["undo"] { #expect((after.undo != nil) == undo.boolValue, comment) }
    if let neighbors = want["neighbors"] {
      #expect(
        after.openNeighbors
          == OpenNeighbors(
            previous: neighbors["previous"]?.stringValue, next: neighbors["next"]?.stringValue),
        comment)
    }
    if let tail = want["tail"] {
      let expected =
        tail.isNull
        ? nil
        : OpenBundleTail(
          labelId: tail["labelId"]?.stringValue ?? "", after: tail["after"]?.intValue ?? -1)
      #expect(after.openBundleTail == expected, comment)
    }
  }

  @Test func steps() throws {
    let all = try fixtureCases(cases, "cases")
    #expect(!all.isEmpty)
    for testCase in all {
      var state = State()
      for (index, step) in (testCase["steps"]?.arrayValue ?? []).enumerated() {
        let comment = Comment(rawValue: "\(caseName(testCase).rawValue), step \(index)")
        let next = state.step(try Self.event(try #require(step["event"])))
        #expect(next.problems == [], comment)
        try check(state, next, step["expect"]?.objectValue ?? [:], comment)
        state = next
      }
    }
  }
}
