import Foundation
import Testing

@testable import InboxCore

private struct Blank: Sendable {}

private typealias State = ListState<Blank, Blank>
private typealias Event = ListEvent<Blank, Blank>

// list-state.spec.ts's random sequences: the same generator, layouts and events, checked against
// the same rules, so a failing seed replays alike on web.
@Suite struct ListStateRandomTests {
  // mulberry32, as the spec's `random(seed)`.
  private struct Random {
    var value: UInt32

    init(seed: UInt32) { value = seed }

    mutating func next() -> Double {
      value = value &+ 0x6d2b_79f5
      var mixed = value
      mixed = (mixed ^ (mixed >> 15)) &* (mixed | 1)
      mixed ^= mixed &+ ((mixed ^ (mixed >> 7)) &* (mixed | 61))
      return Double(mixed ^ (mixed >> 14)) / 4_294_967_296
    }

    mutating func pick<Item>(_ items: [Item]) -> Item {
      items[Int((next() * Double(items.count)).rounded(.down))]
    }
  }

  private static let threads = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l"]
  private static let todos = ["t1", "t2", "t3"]
  private static let labels = ["L", "M"]

  private static func randomLayout(_ random: inout Random) -> [LayoutSection<Blank, Blank>] {
    var sections: [LayoutSection<Blank, Blank>] = []
    for key in ["pinned", "today", "earlier"] {
      if random.next() < 0.2 { continue }
      var entries: [LayoutEntry<Blank, Blank>] = []
      let count = Int((random.next() * 6).rounded(.down))
      for _ in 0..<count {
        let roll = random.next()
        if roll < 0.55 {
          entries.append(.thread(LayoutThread(id: random.pick(threads), data: Blank())))
        } else if roll < 0.7 {
          entries.append(.todo(LayoutTodo(id: random.pick(todos), data: Blank())))
        } else {
          let size = Int((random.next() * 8).rounded(.down))
          let labelId = random.pick(labels)
          var items: [LayoutItem<Blank, Blank>] = []
          for _ in 0..<size {
            if random.next() < 0.75 {
              items.append(.thread(LayoutThread(id: random.pick(threads), data: Blank())))
            } else {
              items.append(.todo(LayoutTodo(id: random.pick(todos), data: Blank())))
            }
          }
          let more = random.next() < 0.4
          let loading = random.next() < 0.2
          entries.append(
            .bundle(LayoutBundle(labelId: labelId, items: items, more: more, loading: loading)))
        }
      }
      sections.append(
        LayoutSection(key: key, title: key, doneAll: key != "pinned", entries: entries))
    }
    return sections
  }

  private static func randomEvent(_ state: State, _ random: inout Random) -> Event {
    let keys = state.rows.map(\.key)
    func anyKey() -> String { keys.isEmpty ? "a" : random.pick(keys) }
    let roll = Int((random.next() * 24).rounded(.down))
    switch roll {
    case 0, 1: return .layout(randomLayout(&random))
    case 2: return .layout(state.layout)
    case 3, 4: return .next
    case 5: return .previous
    case 6: return .enter
    case 7: return .back
    case 8: return .select
    case 9: return .command(action: "done")
    case 10:
      let key = anyKey()
      return .focus(key: key, by: random.next() < 0.5 ? .keyboard : .pointer)
    case 11: return .tap(key: anyKey())
    case 12: return .openThread(id: random.pick(threads))
    case 13: return random.next() < 0.5 ? .closeThread : .closeBundle
    case 14:
      if random.next() < 0.5 {
        return .showAll
      } else {
        return .reveal(key: random.next() < 0.5 ? anyKey() : "todo:new")
      }
    case 15:
      let key = anyKey()
      return .pick(key: key, range: random.next() < 0.3)
    case 16: return random.next() < 0.5 ? .pickAll : .clearSelection
    case 17, 18:
      let removes =
        !state.selection.isEmpty && random.next() < 0.4
        ? state.selection : [state.open ?? state.focus ?? anyKey()]
      let undoable = random.next() < 0.8
      let clearSelection = random.next() < 0.5
      return .act(
        removes: removes, from: state.selection.isEmpty ? .row : .selection,
        undoable: undoable, clearSelection: clearSelection)
    case 19: return random.next() < 0.8 ? .undo : .undoExpired
    case 20:
      let key = anyKey()
      return .anchor(key: key, offset: (random.next() * 300).rounded(.down))
    case 21: return random.next() < 0.5 ? .dismiss : .back
    case 22:
      if random.next() < 0.6 {
        return .openMenu(id: random.pick(["labels", "snooze"]))
      } else {
        return .closeMenu(id: random.pick(["labels", "snooze"]))
      }
    default:
      return random.next() < 0.9 ? .restore(keys: [anyKey()]) : .reset
    }
  }

  private static func name(_ event: Event) -> String {
    switch event {
    case .layout: "layout"
    case .next: "next"
    case .previous: "previous"
    case .enter: "enter"
    case .back: "back"
    case .dismiss: "dismiss"
    case .openMenu: "openMenu"
    case .closeMenu: "closeMenu"
    case .select: "select"
    case .command: "command"
    case .focus: "focus"
    case .tap: "tap"
    case .reveal: "reveal"
    case .openThread: "openThread"
    case .closeThread: "closeThread"
    case .closeBundle: "closeBundle"
    case .showAll: "showAll"
    case .pick: "pick"
    case .pickAll: "pickAll"
    case .clearSelection: "clearSelection"
    case .act: "act"
    case .undo: "undo"
    case .undoExpired: "undoExpired"
    case .restore: "restore"
    case .anchor: "anchor"
    case .reset: "reset"
    }
  }

  private static func itemBundle(_ row: ListRow<Blank, Blank>) -> String?? {
    switch row {
    case .thread(let thread): .some(thread.bundle)
    case .todo(let todo): .some(todo.bundle)
    default: .none
    }
  }

  // the rules of design.md, "The list", that compare a step's state with the one before it.
  private static func stepProblems(_ before: State, _ event: Event, _ after: State) -> [String] {
    var problems: [String] = []
    let type = name(event)
    let nowFocusable = Set(after.focusableKeys)
    let wasFocusable = before.focusableKeys
    if type == "layout" {
      let landed = before.pendingFocus != nil && after.pendingFocus == nil
      let paged = before.bundle?.awaiting != nil && after.bundle?.awaiting == nil
      let closed = before.open != nil && after.open == nil
      if let focus = before.focus, nowFocusable.contains(focus), after.focus != focus, !landed,
        !paged, !closed
      {
        problems.append("a refetch moved focus off a row that is still there")
      }
      if let anchor = before.anchor, after.rows.contains(where: { row in row.key == anchor.key }),
        after.anchor?.key != anchor.key
      {
        problems.append("a refetch moved the scroll anchor")
      }
    }
    let waits = before.bundle?.awaiting == nil && after.bundle?.awaiting != nil
    var undoing = false
    if case .undo = event, before.undo != nil { undoing = true }
    if let lost = before.focus, !nowFocusable.contains(lost),
      after.pendingFocus == before.pendingFocus, !waits, type != "back", type != "reset", !undoing
    {
      let index = wasFocusable.firstIndex(of: lost) ?? -1
      let following = wasFocusable[(index + 1)...].first { key in nowFocusable.contains(key) }
      let preceding = wasFocusable[..<max(0, index)].reversed().first { key in
        nowFocusable.contains(key)
      }
      let label = before.bundle?.labelId
      func insideOf(_ state: State, _ key: String?) -> Bool {
        if let label, let key {
          return state.rows.contains { row in
            row.key == key && itemBundle(row) == .some(label)
          }
        } else {
          return false
        }
      }
      let stays =
        label != nil && after.bundle?.labelId == label && insideOf(before, before.focus)
        && insideOf(after, after.focus)
      let movers = [
        "next", "previous", "focus", "tap", "reveal", "enter", "openThread", "closeBundle",
        "dismiss",
      ]
      let expected =
        stays && !insideOf(after, following)
        ? after.focus : movers.contains(type) ? after.focus : (following ?? preceding)
      if after.focus != expected {
        problems.append(
          "focus went to \(after.focus ?? "null"), not the next row \(expected ?? "null")")
      }
    }
    func inBundle(_ state: State, _ labelId: String) -> Bool {
      guard let row = state.rows.first(where: { row in row.key == state.focus }) else {
        return false
      }
      if case .bundle(let bundle) = row, bundle.labelId == labelId {
        return true
      } else {
        return itemBundle(row) == .some(labelId)
      }
    }
    var keyboard = type == "next" || type == "previous"
    if case .focus(_, let by) = event, by == .keyboard { keyboard = true }
    if keyboard, let bundle = before.bundle, inBundle(before, bundle.labelId),
      after.bundle?.labelId == bundle.labelId, !inBundle(after, bundle.labelId)
    {
      problems.append("keyboard focus left an open bundle that stayed open")
    }
    var closer = type == "dismiss" || type == "back"
    if case .tap(let key) = event, before.rows.contains(where: { row in row.key == key }) {
      closer = true
    }
    if closer && before.menu != nil {
      if after.menu != nil || after.open != before.open
        || after.bundle?.labelId != before.bundle?.labelId
      {
        problems.append("\(type) with a menu open closed more than the menu")
      }
    } else if (type == "dismiss" || type == "back") && before.open != nil
      && after.bundle?.labelId != before.bundle?.labelId
    {
      problems.append("\(type) with a thread open closed its bundle too")
    }
    if case .undo = event, let undo = before.undo, !undo.keys.isEmpty,
      after.pendingFocus == nil && after.focus == nil
    {
      problems.append("undo left nothing to focus")
    }
    return problems
  }

  @Test func everyStepKeepsTheRules() {
    var failures = 0
    for seed in UInt32(1)...400 {
      var random = Random(seed: seed)
      var state = State().step(.layout(Self.randomLayout(&random)))
      for count in 0..<120 {
        let event = Self.randomEvent(state, &random)
        let after = state.step(event)
        let problems = after.problems + Self.stepProblems(state, event, after)
        if !problems.isEmpty {
          Issue.record(
            "seed \(seed), step \(count), \(Self.name(event)): \(problems.joined(separator: "; "))")
          failures += 1
          break
        }
        state = after
      }
      if failures > 5 { break }
    }
  }
}
