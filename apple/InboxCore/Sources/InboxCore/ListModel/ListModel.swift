// the rows and sections every list shows: the inbox (pinned first, then time sections with big
// labels folded into bundles), Snoozed (by wake day) and the rest (newest first), and what "Done
// all" and focus mode take from them. Ported from shared/src/list-model.ts; runs
// shared/testdata/label-group-fixtures.json.

import Foundation

/// what the list model reads of a thread's summary.
public protocol ListThread: Sendable {
  /// gmail thread id.
  var id: String { get }
  /// its labels.
  var labelIds: [String] { get }
}

/// a thread as a list shows it: its summary, snooze, and the date it sorts by (TS `Row`).
public struct ListModelRow<Thread: ListThread>: Sendable {
  /// the thread's summary.
  public var thread: Thread
  /// where it stands with its snooze.
  public var status: SnoozeStatus
  /// when its snooze ends, epoch milliseconds; nil when not snoozed.
  public var snoozeUntil: Int64?
  /// the date it sorts by, epoch milliseconds.
  public var sortDate: Int64
  /// the Gmail threads a joined row stands for, lead first; nil for a thread alone.
  public var members: [String]?

  /// a row.
  public init(
    thread: Thread, status: SnoozeStatus, snoozeUntil: Int64?, sortDate: Int64,
    members: [String]? = nil
  ) {
    self.thread = thread
    self.status = status
    self.snoozeUntil = snoozeUntil
    self.sortDate = sortDate
    self.members = members
  }
}

/// one item of a label group: a thread or a todo (TS `GroupItem`).
public enum ListGroupItem<Thread: ListThread>: Sendable {
  /// one thread.
  case thread(ListModelRow<Thread>)
  /// a todo.
  case todo(Todo)
}

/// the threads and todos of one label folded into one row: a bundle (TS `GroupEntry`).
public struct ListGroupEntry<Thread: ListThread>: Sendable {
  /// the label.
  public let labelId: String
  /// its threads and todos, newest first.
  public let items: [ListGroupItem<Thread>]

  /// a group of `items`, newest first.
  public init(labelId: String, items: [ListGroupItem<Thread>]) {
    self.labelId = labelId
    self.items = items
  }

  /// its threads, newest first.
  public var threads: [ListModelRow<Thread>] {
    items.compactMap { item in
      if case .thread(let row) = item { row } else { nil }
    }
  }

  /// its todos, newest first.
  public var todos: [Todo] {
    items.compactMap { item in
      if case .todo(let todo) = item { todo } else { nil }
    }
  }
}

/// a list entry: a thread, a label group, or a todo (TS `SectionEntry`).
public enum ListSectionEntry<Thread: ListThread>: Sendable {
  /// a thread of its own.
  case thread(ListModelRow<Thread>)
  /// a label group.
  case group(ListGroupEntry<Thread>)
  /// a todo of its own.
  case todo(Todo)
}

/// one section of a list, ready to render (TS `SectionModel`).
public struct ListSectionModel<Thread: ListThread>: Sendable {
  /// key that identifies the section.
  public var key: String
  /// heading.
  public var title: String
  /// its entries, in order.
  public var entries: [ListSectionEntry<Thread>]
  /// whether the heading offers "Done all".
  public var canDoneAll: Bool

  /// a section.
  public init(key: String, title: String, entries: [ListSectionEntry<Thread>], canDoneAll: Bool) {
    self.key = key
    self.title = title
    self.entries = entries
    self.canDoneAll = canDoneAll
  }
}

/// how far a bundle's own list has loaded, as its layout entry says it (TS `BundlePaging`).
public struct ListBundlePaging: Sendable, Hashable {
  /// whether Gmail has more of the label's inbox threads than were fetched.
  public let more: Bool
  /// whether its next page is on its way.
  public let loading: Bool

  /// a bundle's paging.
  public init(more: Bool, loading: Bool) {
    self.more = more
    self.loading = loading
  }
}

/// the sections every list shows and what "Done all" and focus take (`shared/src/list-model.ts`).
public enum ListModel {
  /// returns whether the thread is pinned (Gmail's star).
  public static func isPinned(_ thread: some ListThread) -> Bool {
    thread.labelIds.contains(Bundles.pinnedLabel)
  }

  /// returns the inbox action a row offers: Done, Move to inbox, or neither.
  public static func rowInboxAction<Thread>(_ row: ListModelRow<Thread>) -> InboxAction? {
    ViewFilterRules.inboxAction(
      FilteredThread(labelIds: row.thread.labelIds, snoozed: row.status == .snoozed))
  }

  /// returns the todo of a row's email (any of its Gmail threads, lead first), or nil.
  public static func rowTodo<Thread>(_ byThread: [String: EmailTodo], _ row: ListModelRow<Thread>)
    -> EmailTodo?
  {
    LinkedTodos.rowEmailTodo(byThread, threadIds: row.members ?? [row.thread.id])
  }

  /// builds the inbox's sections.
  ///
  /// Pinned threads and todos first, then time sections; a big label folds into one group, in the
  /// section of its newest thread or todo. Active `todos` sit among the threads by
  /// `TodoRules.todoListDate`, and an unpinned one joins the groups of the labels its tags name
  /// (`todoLabels`) as a thread joins its labels': it counts toward a group and takes part in
  /// choosing one. An email groups by its own labels and those its todo's tags name
  /// (`rowTodoLabels`), together, by the same rule. An open thread or bundle in `held` keeps its
  /// held place: a held thread its date, its pinning and its own row; a held bundle its date, and
  /// stays a bundle however few items are left in it, even none, until Gmail is known to have no
  /// more of its label (`exhausted`), when an empty one leaves.
  public static func inboxSections<Thread>(
    _ rows: [ListModelRow<Thread>], now: Int64, userLabelIds: [String],
    held: HeldPlaces = .none, todos: [Todo] = [], exhausted: Set<String> = [],
    todoLabels: (Todo) -> [String] = { _ in [] },
    rowTodoLabels: (ListModelRow<Thread>) -> [String] = { _ in [] },
    timeZone: TimeZone = .current
  ) -> [ListSectionModel<Thread>] {
    let placed = newestFirst(rows, held: held)
    let pinned = placed.filter { entry in entry.place.pinned }
    let rest = placed.filter { entry in !entry.place.pinned }
    var keptOrder: [String] = []
    for labelId in userLabelIds
    where held.bundles[labelId] != nil && !keptOrder.contains(labelId) {
      keptOrder.append(labelId)
    }
    let kept = Set(keptOrder)
    let loose = TodoRules.newestTodosFirst(todos, timeZone: timeZone)
    var todoDates: [String: Int64] = [:]
    for todo in loose {
      todoDates[todo.id] = TodoRules.todoListDate(todo, timeZone: timeZone)
    }
    func todoDate(_ todo: Todo) -> Int64 { todoDates[todo.id] ?? 0 }
    var threadDates: [String: Int64] = [:]
    for entry in placed {
      threadDates[entry.row.thread.id] = entry.place.date
    }
    func itemDate(_ item: ListGroupItem<Thread>) -> Int64 {
      switch item {
      case .thread(let row): threadDates[row.thread.id] ?? row.sortDate
      case .todo(let todo): todoDate(todo)
      }
    }
    let unsorted: [ListGroupItem<Thread>] =
      rest.map { entry in .thread(entry.row) }
      + loose.filter { todo in !todoPinned(todo, held: held) }.map { todo in .todo(todo) }
    let items = SearchText.stableSorted(unsorted) { left, right in
      itemDate(left) > itemDate(right)
    }
    var entries: [ListSectionEntry<Thread>] = LabelGroups.groupByLabel(
      items,
      labelsOf: { item in
        switch item {
        case .todo(let todo):
          return todoLabels(todo)
        case .thread(let row):
          if placeOf(row, held: held).single {
            return []
          } else {
            return uniqued(row.thread.labelIds + rowTodoLabels(row))
          }
        }
      },
      userLabelIds: userLabelIds, minSize: LabelGroups.minGroupSize, kept: kept
    ).map { entry in
      switch entry {
      case .thread(let item): sectionEntry(item)
      case .group(let labelId, let groupItems):
        .group(ListGroupEntry(labelId: labelId, items: groupItems))
      }
    }
    var out: [ListSectionModel<Thread>] = []
    let pinnedDated: [(entry: ListSectionEntry<Thread>, date: Int64)] =
      pinned.map { entry in (.thread(entry.row), entry.place.date) }
      + loose.filter { todo in todoPinned(todo, held: held) }.map { todo in
        (.todo(todo), todoDate(todo))
      }
    let pinnedEntries = SearchText.stableSorted(pinnedDated) { left, right in
      left.date > right.date
    }
    if !pinnedEntries.isEmpty {
      out.append(
        ListSectionModel(
          key: "pinned", title: "Pinned", entries: pinnedEntries.map(\.entry), canDoneAll: false))
    }
    for labelId in keptOrder where !exhausted.contains(labelId) {
      let present = entries.contains { entry in
        if case .group(let group) = entry { group.labelId == labelId } else { false }
      }
      if !present {
        entries.append(.group(ListGroupEntry(labelId: labelId, items: [])))
      }
    }
    func dateOf(_ entry: ListSectionEntry<Thread>) -> Int64 {
      switch entry {
      case .group(let group):
        held.bundles[group.labelId] ?? group.items.first.map(itemDate) ?? 0
      case .thread(let row): itemDate(.thread(row))
      case .todo(let todo): itemDate(.todo(todo))
      }
    }
    let all = SearchText.stableSorted(entries) { left, right in dateOf(left) > dateOf(right) }
    for section in Sections.sectionize(
      all, headOf: { entry in Sections.pastSection(dateOf(entry), now: now, timeZone: timeZone) })
    {
      out.append(
        ListSectionModel(
          key: section.key, title: section.title, entries: section.items, canDoneAll: true))
    }
    return out
  }

  /// returns the open thread and bundle at the places `sections` shows them.
  ///
  /// The open thread on its own row or in a bundle, and the open bundle by its label and the date
  /// of its newest item; and the focused thread, when it isn't the open one, by whether it is
  /// pinned now; and the focused todo (`focusedTodo`) the same way, under its row key.
  public static func openPlaces<Thread>(
    _ sections: [ListSectionModel<Thread>], openBundle: String?, openId: String?,
    focusedId: String? = nil, focusedTodo: String? = nil, timeZone: TimeZone = .current
  ) -> HeldPlaces {
    var threads: [String: ThreadPlace] = [:]
    var bundles: [String: Int64] = [:]
    var pins: [String: Bool] = [:]
    let pinFocused = focusedId != openId ? focusedId : nil
    func place(_ row: ListModelRow<Thread>, _ held: ThreadPlace) {
      if let openId, row.thread.id == openId {
        threads[openId] = held
      } else if let pinFocused, row.thread.id == pinFocused {
        pins[pinFocused] = isPinned(row.thread)
      }
    }
    func placeTodo(_ todo: Todo) {
      if todo.id == focusedTodo { pins[ListRowKey.todo(todo.id)] = todo.pinned }
    }
    for section in sections {
      for entry in section.entries {
        switch entry {
        case .todo(let todo):
          placeTodo(todo)
        case .thread(let row):
          place(row, ThreadPlace(date: row.sortDate, pinned: section.key == "pinned", single: true))
        case .group(let group):
          if group.labelId == openBundle {
            bundles[group.labelId] =
              switch group.items.first {
              case nil: 0
              case .thread(let row): row.sortDate
              case .todo(let todo): TodoRules.todoListDate(todo, timeZone: timeZone)
              }
          }
          for row in group.threads {
            place(row, ThreadPlace(date: row.sortDate, pinned: false, single: false))
          }
          for todo in group.todos { placeTodo(todo) }
        }
      }
    }
    return HeldPlaces(threads: threads, bundles: bundles, pins: pins)
  }

  /// builds Snoozed: soonest wake first, threads and snoozed `todos` together, by wake day.
  public static func snoozedSections<Thread>(
    _ rows: [ListModelRow<Thread>], now: Int64, todos: [Todo] = [],
    timeZone: TimeZone = .current
  ) -> [ListSectionModel<Thread>] {
    let loose = TodoRules.newestTodosFirst(todos, timeZone: timeZone)
    let dated: [(entry: ListSectionEntry<Thread>, date: Int64)] =
      rows.map { row in (.thread(row), row.snoozeUntil ?? now) }
      + loose.map { todo in
        let wake = todo.snoozeUntil.flatMap { iso in LocalTime.toEpoch(iso, timeZone: timeZone) }
        return (.todo(todo), wake ?? now)
      }
    let sorted = SearchText.stableSorted(dated) { left, right in left.date < right.date }
    return Sections.sectionize(
      sorted, headOf: { item in Sections.futureSection(item.date, now: now, timeZone: timeZone) }
    ).map { section in
      ListSectionModel(
        key: section.key, title: section.title, entries: section.items.map(\.entry),
        canDoneAll: false)
    }
  }

  /// builds any other mailbox or a search: newest first in time sections, an open thread in
  /// `held` at its held date, and `todos` among the threads by `TodoRules.todoListDate`.
  public static func plainSections<Thread>(
    _ rows: [ListModelRow<Thread>], now: Int64, held: HeldPlaces = .none, todos: [Todo] = [],
    timeZone: TimeZone = .current
  ) -> [ListSectionModel<Thread>] {
    let loose = TodoRules.newestTodosFirst(todos, timeZone: timeZone)
    let dated: [(entry: ListSectionEntry<Thread>, date: Int64)] =
      newestFirst(rows, held: held).map { entry in (.thread(entry.row), entry.place.date) }
      + loose.map { todo in (.todo(todo), TodoRules.todoListDate(todo, timeZone: timeZone)) }
    let sorted = SearchText.stableSorted(dated) { left, right in left.date > right.date }
    return Sections.sectionize(
      sorted, headOf: { item in Sections.pastSection(item.date, now: now, timeZone: timeZone) }
    ).map { section in
      ListSectionModel(
        key: section.key, title: section.title, entries: section.items.map(\.entry),
        canDoneAll: false)
    }
  }

  /// returns sections as the list state takes them: threads, todos, and each label group as a
  /// bundle with its paging from `paging`.
  public static func layoutSections<Thread>(
    _ sections: [ListSectionModel<Thread>], paging: (String) -> ListBundlePaging
  ) -> [LayoutSection<ListModelRow<Thread>, Todo>] {
    sections.map { section in
      LayoutSection(
        key: section.key, title: section.title, doneAll: section.canDoneAll,
        entries: section.entries.map { entry -> LayoutEntry<ListModelRow<Thread>, Todo> in
          switch entry {
          case .thread(let row):
            return .thread(LayoutThread(id: row.thread.id, data: row))
          case .todo(let todo):
            return .todo(LayoutTodo(id: todo.id, data: todo))
          case .group(let group):
            let bundlePaging = paging(group.labelId)
            return .bundle(
              LayoutBundle(
                labelId: group.labelId,
                items: group.items.map { item -> LayoutItem<ListModelRow<Thread>, Todo> in
                  switch item {
                  case .thread(let row): .thread(LayoutThread(id: row.thread.id, data: row))
                  case .todo(let todo): .todo(LayoutTodo(id: todo.id, data: todo))
                  }
                },
                more: bundlePaging.more, loading: bundlePaging.loading))
          }
        })
    }
  }

  /// returns every row key a layout holds: threads (in bundles too), todos and bundles.
  public static func layoutKeys<ThreadData, TodoData>(
    _ sections: [LayoutSection<ThreadData, TodoData>]
  ) -> Set<String> {
    var keys: Set<String> = []
    for section in sections {
      for entry in section.entries {
        switch entry {
        case .thread(let thread): keys.insert(ListRowKey.thread(thread.id))
        case .todo(let todo): keys.insert(ListRowKey.todo(todo.id))
        case .bundle(let bundle):
          keys.insert(ListRowKey.bundle(bundle.labelId))
          for item in bundle.items { keys.insert(item.rowKey) }
        }
      }
    }
    return keys
  }

  /// returns the unpinned thread ids a section's "Done all" sweeps.
  public static func doneAllIds<Thread>(_ section: ListSectionModel<Thread>) -> [String] {
    section.entries.flatMap { entry -> [ListModelRow<Thread>] in
      switch entry {
      case .todo: []
      case .thread(let row): [row]
      case .group(let group): group.threads
      }
    }
    .filter { row in !isPinned(row.thread) }
    .map { row in row.thread.id }
  }

  /// returns the unpinned todos a section's "Done all" sweeps: its todo rows and its bundles'.
  public static func doneAllTodos<Thread>(_ section: ListSectionModel<Thread>) -> [Todo] {
    section.entries.flatMap { entry -> [Todo] in
      switch entry {
      case .todo(let todo): [todo]
      case .group(let group): group.todos
      case .thread: []
      }
    }
    .filter { todo in !todo.pinned }
  }

  /// applies focus mode to the inbox's sections: pinned rows, the open thread, and the focused
  /// thread or todo while `held` holds it pinned.
  public static func focusInboxSections<Thread>(
    _ sections: [ListSectionModel<Thread>], openId: String?, held: HeldPlaces = .none
  ) -> FocusResult<ListSectionModel<Thread>> {
    Focus.focusSections(
      sections, entries: \.entries,
      entryOf: { entry in
        switch entry {
        case .thread(let row):
          return .thread(id: row.thread.id, labelIds: row.thread.labelIds)
        case .todo(let todo):
          return .todo(pinned: todo.pinned || held.pins[ListRowKey.todo(todo.id)] == true)
        case .group(let group):
          return .bundle(threadIds: group.threads.map { row in row.thread.id })
        }
      },
      openId: openId, heldPins: held.pins)
  }

  // a row's place as a list shows it: its held place while open, else its own, with its held
  // pinning while focused.
  private static func placeOf<Thread>(_ row: ListModelRow<Thread>, held: HeldPlaces)
    -> ThreadPlace
  {
    held.threads[row.thread.id]
      ?? ThreadPlace(
        date: row.sortDate, pinned: held.pins[row.thread.id] ?? isPinned(row.thread),
        single: false)
  }

  private static func newestFirst<Thread>(_ rows: [ListModelRow<Thread>], held: HeldPlaces)
    -> [(row: ListModelRow<Thread>, place: ThreadPlace)]
  {
    ThreadDates.newestThreadsFirst(
      rows.map { row in (row: row, place: placeOf(row, held: held)) },
      idOf: { entry in entry.row.thread.id }, dateOf: { entry in entry.place.date })
  }

  private static func todoPinned(_ todo: Todo, held: HeldPlaces) -> Bool {
    held.pins[ListRowKey.todo(todo.id)] ?? todo.pinned
  }

  private static func sectionEntry<Thread>(_ item: ListGroupItem<Thread>)
    -> ListSectionEntry<Thread>
  {
    switch item {
    case .thread(let row): .thread(row)
    case .todo(let todo): .todo(todo)
    }
  }

  private static func uniqued(_ labels: [String]) -> [String] {
    var seen: Set<String> = []
    return labels.filter { label in seen.insert(label).inserted }
  }
}
