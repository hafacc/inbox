import Foundation
import Testing

@testable import InboxCore

@Suite struct LabelGroupFixtureTests {
  let cases: JSONValue
  let now: Int64

  init() throws {
    cases = try fixture("label-group-fixtures.json")
    now = try #require(cases["now"]?.stringValue.flatMap(Self.epoch))
  }

  private static func epoch(_ iso: String) -> Int64? {
    LocalTime.toEpoch(iso, timeZone: newYork)
  }

  private static func required<Value>(_ value: Value?) throws -> Value {
    try #require(value)
  }

  private static func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
  }

  private static func rows(_ threads: [JSONValue]) throws -> [ListModelTestRow] {
    try threads.map { thread in
      let id = try #require(thread["id"]?.stringValue)
      let date = try #require(thread["date"]?.stringValue.flatMap(epoch))
      return ListModelRow(
        thread: ListModelTestThread(id: id, labelIds: strings(thread["labels"])), status: .none,
        snoozeUntil: nil, sortDate: date)
    }
  }

  private static func held(_ value: JSONValue?) throws -> HeldPlaces {
    var threads: [String: ThreadPlace] = [:]
    for (id, place) in value?["threads"]?.objectValue ?? [:] {
      let date: Int64 = try #require(place["date"]?.stringValue.flatMap(epoch))
      let pinned = try Self.required(place["pinned"]?.boolValue)
      let single = try Self.required(place["single"]?.boolValue)
      threads[id] = ThreadPlace(date: date, pinned: pinned, single: single)
    }
    var bundles: [String: Int64] = [:]
    for (labelId, date) in value?["bundles"]?.objectValue ?? [:] {
      bundles[labelId] = try Self.required(date.stringValue.flatMap(epoch))
    }
    var pins: [String: Bool] = [:]
    for (key, pinned) in value?["pins"]?.objectValue ?? [:] {
      pins[key] = try Self.required(pinned.boolValue)
    }
    return HeldPlaces(threads: threads, bundles: bundles, pins: pins)
  }

  private static func shapes(_ value: JSONValue?) throws -> [ListModelSectionShape] {
    try (value?.arrayValue ?? []).map { section in
      ListModelSectionShape(
        key: try #require(section["key"]?.stringValue), entries: strings(section["entries"]))
    }
  }

  @Test func preview() throws {
    for testCase in try fixtureCases(cases, "preview") {
      let count = try #require(testCase["threads"]?.int64Value)
      let rows = (0..<count).map { index in listModelRow("g\(index)", 1 + index, ["INBOX", "L"]) }
      let sections = ListModel.inboxSections(
        rows, now: listModelNow, userLabelIds: ["L"],
        held: HeldPlaces(bundles: ["L": listModelNow]), timeZone: newYork)
      var events: [ListEvent<ListModelTestRow, Todo>] = [.tap(key: ListRowKey.bundle("L"))]
      if testCase["showAll"]?.boolValue == true { events.append(.showAll) }
      var state = listModelState(sections)
      for event in events { state = state.step(event) }
      #expect(state.problems == [], caseName(testCase))
      let shown = state.rows.filter { row in
        if case .thread(let item) = row { item.bundle == "L" } else { false }
      }.count
      #expect(Int64(shown) == testCase["expect"]?["shown"]?.int64Value, caseName(testCase))
      #expect(
        count - Int64(shown) == testCase["expect"]?["hidden"]?.int64Value, caseName(testCase))
    }
  }

  @Test func inbox() throws {
    for testCase in try fixtureCases(cases, "inbox") {
      let threads = testCase["threads"]?.arrayValue ?? []
      let todoFixtures = testCase["todos"]?.arrayValue ?? []
      var todoLabels: [String: [String]] = [:]
      var todos: [Todo] = []
      for todoFixture in todoFixtures {
        let id = try #require(todoFixture["id"]?.stringValue)
        let date = try #require(todoFixture["date"]?.stringValue.flatMap(Self.epoch))
        var todo = TodoRules.newTodo(id: id, text: id, now: date)
        todo.pinned = todoFixture["pinned"]?.boolValue ?? false
        todos.append(todo)
        todoLabels[id] = Self.strings(todoFixture["labels"])
      }
      var rowTodoLabels: [String: [String]] = [:]
      for thread in threads {
        if let id = thread["id"]?.stringValue, rowTodoLabels[id] == nil {
          rowTodoLabels[id] = Self.strings(thread["todoLabels"])
        }
      }
      let tagged = threads.compactMap { thread in
        thread["todoLabels"] == nil ? nil : thread["id"]?.stringValue
      }
      let sections = ListModel.inboxSections(
        try Self.rows(threads), now: now, userLabelIds: Self.strings(testCase["bundleLabels"]),
        held: try Self.held(testCase["held"]), todos: todos,
        exhausted: Set(Self.strings(testCase["exhausted"])),
        todoLabels: { todo in todoLabels[todo.id] ?? [] },
        rowTodoLabels: { row in rowTodoLabels[row.thread.id] ?? [] }, timeZone: newYork)
      let byThread = listModelEmailTodos(Self.strings(testCase["todoThreads"]) + tagged)
      #expect(
        listModelShape(sections, byThread: byThread) == (try Self.shapes(testCase["sections"])),
        caseName(testCase))
    }
  }

  @Test func plain() throws {
    for testCase in try fixtureCases(cases, "plain") {
      let sections = ListModel.plainSections(
        try Self.rows(testCase["threads"]?.arrayValue ?? []), now: now,
        held: try Self.held(testCase["held"]), timeZone: newYork)
      #expect(
        listModelShape(sections) == (try Self.shapes(testCase["sections"])), caseName(testCase))
    }
  }

  @Test func everySectionRuns() throws {
    for key in ["preview", "inbox", "plain"] {
      _ = try fixtureCases(cases, key)
    }
  }
}
