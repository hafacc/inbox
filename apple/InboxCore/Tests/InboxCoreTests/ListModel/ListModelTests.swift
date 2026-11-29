import Foundation
import Testing

@testable import InboxCore

@Suite struct ListModelTests {
  private let now = listModelNow
  private let hour = listModelHour

  private func row(_ id: String, _ hoursAgo: Int64, _ labelIds: [String] = ["INBOX"])
    -> ListModelTestRow
  {
    listModelRow(id, hoursAgo, labelIds)
  }

  private func todo(_ id: String, _ hoursAgo: Int64, edit: (inout Todo) -> Void = { _ in })
    -> Todo
  {
    var made = TodoRules.newTodo(id: id, text: id, now: now - hoursAgo * hour)
    edit(&made)
    return made
  }

  private func inbox(
    _ rows: [ListModelTestRow], _ userLabelIds: [String], held: HeldPlaces = .none,
    todos: [Todo] = [], todoLabels: @escaping (Todo) -> [String] = { _ in [] }
  ) -> [ListModelTestSection] {
    ListModel.inboxSections(
      rows, now: now, userLabelIds: userLabelIds, held: held, todos: todos,
      todoLabels: todoLabels, timeZone: newYork)
  }

  private func plain(_ rows: [ListModelTestRow], todos: [Todo] = []) -> [ListModelTestSection] {
    ListModel.plainSections(rows, now: now, todos: todos, timeZone: newYork)
  }

  private func open(
    _ sections: [ListModelTestSection], _ openBundle: String?, _ openId: String?,
    _ focusedId: String? = nil, _ focusedTodo: String? = nil
  ) -> HeldPlaces {
    ListModel.openPlaces(
      sections, openBundle: openBundle, openId: openId, focusedId: focusedId,
      focusedTodo: focusedTodo, timeZone: newYork)
  }

  private func layoutKeys(_ sections: [ListModelTestSection]) -> Set<String> {
    ListModel.layoutKeys(ListModel.layoutSections(sections, paging: listModelNoMore))
  }

  private func kinds(_ section: ListModelTestSection) -> [String] {
    section.entries.map { entry in
      switch entry {
      case .thread: "thread"
      case .group: "group"
      case .todo: "todo"
      }
    }
  }

  @Test func pinnedOnTopThenTimeSectionsWithLabelGroups() throws {
    let rows = [
      row("today-1", 1), row("pinned-old", 400, ["INBOX", "STARRED"]),
      row("gh-1", 2, ["INBOX", "Label_gh"]), row("gh-2", 3, ["INBOX", "Label_gh"]),
      row("gh-3", 4, ["INBOX", "Label_gh"]), row("yesterday", 20),
    ]
    let sections = inbox(rows, ["Label_gh"])
    #expect(sections.map(\.key) == ["pinned", "today", "yesterday"])
    #expect(sections[0].canDoneAll == false)
    #expect(kinds(sections[1]) == ["thread", "group"])
    #expect(ListModel.doneAllIds(sections[1]) == ["today-1", "gh-1", "gh-2", "gh-3"])
  }

  @Test func threadListedTwiceShowsOnceAtNewestDate() {
    let rows = [row("a", 30), row("b", 2), row("a", 1)]
    let sections = inbox(rows, [])
    #expect(layoutKeys(sections) == ["a", "b"])
    #expect(sections.map(\.key) == ["today"])
    #expect(plain(rows).flatMap(listModelEntryIds) == ["a", "b"])
  }

  @Test func layoutKeysIncludeThreadsInsideGroupsAndGroups() {
    let rows = [
      row("a", 1), row("g1", 2, ["INBOX", "L"]), row("g2", 3, ["INBOX", "L"]),
      row("g3", 4, ["INBOX", "L"]),
    ]
    #expect(layoutKeys(inbox(rows, ["L"])) == ["a", "g1", "g2", "g3", ListRowKey.bundle("L")])
  }

  @Test func jAndKWalkRowsAndGroupHeadersEnteringExpandedGroups() {
    let rows = [row("a", 1)] + (1...7).map { index in row("g\(index)", 1 + index, ["INBOX", "L"]) }
    let sections = inbox(rows, ["L"])
    let group = ListRowKey.bundle("L")
    #expect(listModelState(sections).focusableKeys == ["a", group])
    #expect(
      listModelState(sections, .tap(key: group)).focusableKeys
        == ["a", group, "g1", "g2", "g3", "g4", "g5"])
    #expect(listModelState(sections, .tap(key: group), .showAll).focusableKeys.count == 9)
  }

  @Test func groupHoldingOpenThreadIsOpen() {
    let rows = [
      row("a", 1), row("g1", 2, ["INBOX", "L"]), row("g2", 3, ["INBOX", "L"]),
      row("g3", 4, ["INBOX", "L"]), row("g4", 5, ["INBOX", "L"]),
    ]
    let sections = inbox(rows, ["L"])
    let group = ListRowKey.bundle("L")
    let inside = listModelState(sections, .openThread(id: "g4"))
    #expect(inside.focusableKeys == ["a", group, "g1", "g2", "g3", "g4"])
    #expect(inside.bundle?.labelId == "L")
    #expect(listModelState(sections, .openThread(id: "a")).bundle == nil)
  }

  @Test func snoozedListsSoonestWakeFirst() {
    var later = row("later", 1)
    later.status = .snoozed
    later.snoozeUntil = now + 48 * hour
    var soon = row("soon", 1)
    soon.status = .snoozed
    soon.snoozeUntil = now + 2 * hour
    let sections = ListModel.snoozedSections([later, soon], now: now, timeZone: newYork)
    #expect(sections.map(\.title) == ["Today", "This Wednesday"])
  }

  @Test func bundleSpanningSectionsIsOneStopUnderNewestThreadsSection() {
    let rows = [
      row("a", 1), row("g1", 2, ["INBOX", "L"]), row("b", 20), row("g2", 21, ["INBOX", "L"]),
      row("g3", 400, ["INBOX", "L"]),
    ]
    let group = ListRowKey.bundle("L")
    #expect(
      listModelState(inbox(rows, ["L"]), .tap(key: group)).focusableKeys
        == ["a", group, "g1", "g2", "g3", "b"])
  }

  @Test func openThreadAndBundleHeldWhereListShowsThem() {
    let rows = [
      row("a", 1), row("p", 2, ["INBOX", "STARRED"]), row("g1", 3, ["INBOX", "L"]),
      row("g2", 4, ["INBOX", "L"]), row("g3", 30, ["INBOX", "L"]),
    ]
    let sections = inbox(rows, ["L"])
    let single = open(sections, nil, "p")
    #expect(single.threads == ["p": ThreadPlace(date: now - 2 * hour, pinned: true, single: true)])
    #expect(single.bundles.isEmpty)
    let inside = open(sections, "L", "g2")
    #expect(
      inside.threads == ["g2": ThreadPlace(date: now - 4 * hour, pinned: false, single: false)])
    #expect(inside.bundles == ["L": now - 3 * hour])
    #expect(inside.pins.isEmpty)
  }

  @Test func focusedThreadNotOpenHoldsOnlyItsPinning() {
    let rows = [
      row("a", 1), row("p", 2, ["INBOX", "STARRED"]), row("g1", 3, ["INBOX", "L"]),
      row("g2", 4, ["INBOX", "L"]),
    ]
    let sections = inbox(rows, ["L"])
    let pinned = open(sections, nil, nil, "p")
    #expect(pinned.threads.isEmpty)
    #expect(pinned.pins == ["p": true])
    #expect(open(sections, "L", nil, "g2").pins == ["g2": false])
    let opened = open(sections, nil, "a", "a")
    #expect(Array(opened.threads.keys) == ["a"])
    #expect(opened.pins.isEmpty)
  }

  @Test func todosSitAmongInboxThreadsByTimePinnedOnesInPinned() {
    let rows = [row("new", 1), row("pinned", 30, ["INBOX", "STARRED"]), row("old", 20)]
    let todos = [
      todo("between", 2), todo("pinned-todo", 5) { item in item.pinned = true },
      todo("yesterday-todo", 21),
    ]
    let sections = inbox(rows, [], todos: todos)
    #expect(
      sections.map(listModelEntryIds) == [
        ["todo:pinned-todo", "pinned"], ["new", "todo:between"], ["old", "todo:yesterday-todo"],
      ])
    #expect(ListModel.doneAllTodos(sections[1]).map(\.id) == ["between"])
    #expect(ListModel.doneAllIds(sections[1]) == ["new"])
    #expect(
      listModelState(sections).focusableKeys == [
        "todo:pinned-todo", "pinned", "new", "todo:between", "old", "todo:yesterday-todo",
      ])
    #expect(open(sections, nil, "new").threads.count == 1)
  }

  @Test func sameTimeTodosKeepKeyOrderWhateverOrderTheyComeIn() throws {
    let first = todo("first", 2)
    let position = try #require(TodoPosition.positionAbove(TodoRules.ownKey(first), id: "next"))
    let next = todo("next", 0) { item in item.position = position }
    let later = todo("later", 1)
    let rows = [row("mail", 3)]
    for todos in [[next, first, later], [first, later, next]] {
      let expected = [["todo:later", "todo:next", "todo:first", "mail"]]
      #expect(inbox(rows, [], todos: todos).map(listModelEntryIds) == expected)
      #expect(plain(rows, todos: todos).map(listModelEntryIds) == expected)
    }
  }

  @Test func snoozedTodosWakeInOrderDoneOnesByWhenDone() {
    var snoozedRow = row("later", 1)
    snoozedRow.snoozeUntil = now + 3 * hour
    let soon = todo("soon", 1) { item in
      item.snoozeUntil = LocalTime.toIso(now + hour, timeZone: newYork)
    }
    #expect(
      ListModel.snoozedSections([snoozedRow], now: now, todos: [soon], timeZone: newYork)
        .map(listModelEntryIds) == [["todo:soon", "later"]])
    let done = todo("done", 2) { item in item.state = .done }
    #expect(
      plain([row("mail", 1), row("older", 3)], todos: [done]).map(listModelEntryIds) == [
        ["mail", "todo:done", "older"]
      ])
  }

  @Test func searchTodosOfEveryKindSitAmongThreadsByListDate() {
    let active = todo("active", 2)
    let done = todo("done", 4) { item in item.state = .done }
    let woken = todo("woken", 30) { item in
      item.snoozeUntil = LocalTime.toIso(now - 3 * hour, timeZone: newYork)
    }
    #expect(
      plain([row("mail", 1), row("older", 5)], todos: [done, woken, active]).map(listModelEntryIds)
        == [["mail", "todo:active", "todo:woken", "todo:done", "older"]])
  }

  @Test func rowOffersDoneInInboxOrSnoozedMoveToInboxElsewhereNeitherInSpam() {
    #expect(ListModel.rowInboxAction(row("inbox", 1)) == .done)
    var asleep = row("asleep", 1, [])
    asleep.status = .snoozed
    #expect(ListModel.rowInboxAction(asleep) == .done)
    #expect(ListModel.rowInboxAction(row("archived", 1, ["Label_1"])) == .inbox)
    #expect(ListModel.rowInboxAction(row("junk", 1, ["SPAM"])) == nil)
  }

  @Test func doneAllTakesOwnTodosAndBundlesTodosPinnedAside() throws {
    let sections = inbox(
      [row("a", 1), row("g1", 3, ["INBOX", "L"])], ["L"],
      todos: [
        todo("loose", 2), todo("tagged", 4), todo("pinned", 5) { item in item.pinned = true },
      ],
      todoLabels: { item in item.id == "loose" ? [] : ["L"] })
    let section = try #require(sections.count > 1 ? sections[1] : nil)
    #expect(kinds(section) == ["thread", "todo", "group"])
    #expect(ListModel.doneAllTodos(section).map(\.id) == ["loose", "tagged"])
  }

  @Test func focusModeKeepsFocusedUnpinnedThreadInPinnedWhileHeld() {
    let rows = [row("unpinned", 1), row("other", 2)]
    let held = HeldPlaces(pins: ["unpinned": true])
    let result = ListModel.focusInboxSections(inbox(rows, [], held: held), openId: nil, held: held)
    #expect(result.sections.map(\.key) == ["pinned"])
    #expect(result.sections.map(listModelEntryIds) == [["unpinned"]])
    #expect(result.hidden == 1)
  }

  @Test func focusModeKeepsTodoHeldPinnedAndHidesUnpinnedOnes() {
    let todos = [todo("held", 1), todo("other", 2)]
    let held = HeldPlaces(pins: [ListRowKey.todo("held"): true])
    let result = ListModel.focusInboxSections(
      inbox([], [], held: held, todos: todos), openId: nil, held: held)
    #expect(result.sections.map(listModelEntryIds) == [["todo:held"]])
    #expect(result.hidden == 1)
  }

  @Test func eachThreadShowsInOnePlace() {
    let rows = [
      row("a", 1), row("pinned", 2, ["INBOX", "STARRED", "L"]), row("g1", 3, ["INBOX", "L"]),
      row("g1", 30, ["INBOX", "L"]), row("g2", 4, ["INBOX", "L"]), row("g3", 5, ["INBOX", "L"]),
      row("held", 6, ["INBOX", "L"]),
    ]
    let held = HeldPlaces(
      threads: ["held": ThreadPlace(date: now - 6 * hour, pinned: false, single: true)])
    let list = listModelState(
      inbox(rows, ["L"], held: held), .tap(key: ListRowKey.bundle("L")),
      .openThread(id: "held"))
    let threadRows = list.rows.compactMap { listed in
      if case .thread(let item) = listed { item.id } else { nil }
    }
    #expect(threadRows.sorted() == ["a", "held", "pinned"])
    let todoRows = list.rows.filter { listed in
      if case .todo = listed { true } else { false }
    }
    #expect(todoRows.isEmpty)
    let bundle = list.rows.compactMap { listed in
      if case .bundle(let item) = listed { item } else { nil }
    }.first
    #expect(bundle?.threads.map(\.id) == ["g1", "g2", "g3"])
  }

  @Test func refreshMergedIntoBundlePagesKeepsOpenBundle() throws {
    let rows = (0..<30).map { index in row("g\(index)", Int64(1 + index), ["INBOX", "L"]) }
    let held = HeldPlaces(bundles: ["L": now - hour])
    func paging(_ labelId: String) -> ListBundlePaging {
      ListBundlePaging(more: true, loading: false)
    }
    var list = ListModelTestState().step(
      .layout(ListModel.layoutSections(inbox(rows, ["L"], held: held), paging: paging)))
    let events: [ListEvent<ListModelTestRow, Todo>] = [
      .tap(key: ListRowKey.bundle("L")), .showAll, .focus(key: "g20", by: .pointer),
      .anchor(key: "g18", offset: 120),
    ]
    for event in events { list = list.step(event) }
    let before = list
    let merged = try #require(
      Bundles.mergeFirstPage(
        existing: rows.map(\.thread.id), page: rows.prefix(10).map(\.thread.id)))
    list = list.step(
      .layout(
        ListModel.layoutSections(
          inbox(rows.filter { listed in merged.contains(listed.thread.id) }, ["L"], held: held),
          paging: paging)))
    #expect(list.problems == [])
    #expect(list.rows.map(\.key) == before.rows.map(\.key))
    #expect(list.focus == "g20")
    #expect(list.reveal == before.reveal)
    #expect(list.anchor == ListAnchor(key: "g18", offset: 120))
    #expect(list.bundle?.labelId == "L")
  }

  @Test func joinedRowsTodoIsFirstOfItsThreadsWithOneLeadFirst() {
    var joined = row("lead", 2)
    joined.members = ["lead", "reply"]
    #expect(ListModel.rowTodo(listModelEmailTodos(["reply"]), joined)?.threadId == "reply")
    #expect(ListModel.rowTodo(listModelEmailTodos(["reply", "lead"]), joined)?.threadId == "lead")
    #expect(ListModel.rowTodo(listModelEmailTodos(["other"]), joined) == nil)
    #expect(ListModel.rowTodo(listModelEmailTodos(["lead"]), row("lead", 2))?.threadId == "lead")
  }

  @Test func openPlacesHoldsFocusedTodosPinningUnderItsRowKey() {
    let sections = inbox(
      [row("g1", 1, ["INBOX", "L"])], ["L"],
      todos: [todo("tagged", 2), todo("loose", 3) { item in item.pinned = true }],
      todoLabels: { item in item.id == "tagged" ? ["L"] : [] })
    #expect(open(sections, nil, nil, nil, "tagged").pins == [ListRowKey.todo("tagged"): false])
    #expect(open(sections, nil, nil, nil, "loose").pins == [ListRowKey.todo("loose"): true])
  }

  private struct ListModelLists {
    let rows: [ListModelTestRow]
    let todos: [Todo]
  }

  // the sections after pinning the focused row: held places taken while focused, then the pin.
  private func pinFocused(
    _ by: FocusSource, _ focus: String, pinned: ListModelLists, unpinned: ListModelLists
  ) -> [[String]] {
    let before = inbox(unpinned.rows, [], todos: unpinned.todos)
    let list = listModelState(before, .focus(key: focus, by: by))
    let key = HeldPlaces.pinHeldFocus(list.focus, focusBy: list.focusBy)
    var held = HeldPlaces.none.holding(
      open(before, nil, nil, ListRowKey.threadId(key), ListRowKey.todoId(key)))
    func pinnedNow(_ current: HeldPlaces) -> [ListModelTestSection] {
      inbox(pinned.rows, [], held: current, todos: pinned.todos)
    }
    held = held.holding(
      open(pinnedNow(held), nil, nil, ListRowKey.threadId(key), ListRowKey.todoId(key)))
    return pinnedNow(held).map(listModelEntryIds)
  }

  @Test func pinnedAfterClickOrTapMovesToPinnedAtOnce() {
    let todos = [todo("t", 1)]
    let rows = [row("a", 2)]
    let unpinned = ListModelLists(rows: rows, todos: todos)
    let pinnedTodo = ListModelLists(
      rows: rows, todos: [todo("t", 1) { item in item.pinned = true }])
    let pinnedRow = ListModelLists(rows: [row("a", 2, ["INBOX", "STARRED"])], todos: todos)
    #expect(
      pinFocused(.pointer, ListRowKey.todo("t"), pinned: pinnedTodo, unpinned: unpinned) == [
        [ListRowKey.todo("t")], ["a"],
      ])
    #expect(
      pinFocused(.pointer, "a", pinned: pinnedRow, unpinned: unpinned) == [
        ["a"], [ListRowKey.todo("t")],
      ])
  }

  @Test func pinnedWhileKeyboardFocusedWaitsForFocusToLeave() {
    let todos = [todo("t", 1)]
    let rows = [row("a", 2)]
    let unpinned = ListModelLists(rows: rows, todos: todos)
    let pinnedTodo = ListModelLists(
      rows: rows, todos: [todo("t", 1) { item in item.pinned = true }])
    let pinnedRow = ListModelLists(rows: [row("a", 2, ["INBOX", "STARRED"])], todos: todos)
    #expect(
      pinFocused(.keyboard, ListRowKey.todo("t"), pinned: pinnedTodo, unpinned: unpinned) == [
        [ListRowKey.todo("t"), "a"]
      ])
    #expect(
      pinFocused(.keyboard, "a", pinned: pinnedRow, unpinned: unpinned) == [
        [ListRowKey.todo("t"), "a"]
      ])
  }
}
