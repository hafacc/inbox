// how a mail list is used: which rows it shows in what order, keyboard focus, the open thread, the
// open bundle and its paging, selection, the scroll anchor, rows on their way out, and undo. One
// pure transition (`ListState.step`) takes every event. Ported from shared/src/list-state.ts; runs
// shared/testdata/list-state-fixtures.json. The rules it keeps are in docs/design.md, "The list".

/// threads an open bundle shows before "Show N more".
public let listGroupPreview = 5

/// a thread as a layout gives it: its id and what the app draws it from.
public struct LayoutThread<ThreadData: Sendable>: Sendable {
  /// gmail thread id.
  public let id: String
  /// the app's own data for the row.
  public let data: ThreadData

  /// a layout thread.
  public init(id: String, data: ThreadData) {
    self.id = id
    self.data = data
  }
}

/// a todo as a layout gives it: its id and what the app draws it from.
public struct LayoutTodo<TodoData: Sendable>: Sendable {
  /// todo id.
  public let id: String
  /// the app's own data for the row.
  public let data: TodoData

  /// a layout todo.
  public init(id: String, data: TodoData) {
    self.id = id
    self.data = data
  }
}

/// one item of a bundle: a thread or a todo.
public enum LayoutItem<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// a thread.
  case thread(LayoutThread<ThreadData>)
  /// a todo.
  case todo(LayoutTodo<TodoData>)

  /// the thread's or todo's id.
  public var id: String {
    switch self {
    case .thread(let thread): thread.id
    case .todo(let todo): todo.id
    }
  }

  /// its row key: its thread's or its todo's.
  public var rowKey: String {
    switch self {
    case .thread(let thread): ListRowKey.thread(thread.id)
    case .todo(let todo): ListRowKey.todo(todo.id)
    }
  }
}

/// a bundle of one label's threads and todos, as a layout gives it.
public struct LayoutBundle<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// the label.
  public let labelId: String
  /// its threads and todos, in the order it shows them.
  public let items: [LayoutItem<ThreadData, TodoData>]
  /// whether Gmail has more of the label's inbox threads than were fetched.
  public let more: Bool
  /// whether a next page is on its way.
  public let loading: Bool

  /// a layout bundle.
  public init(
    labelId: String, items: [LayoutItem<ThreadData, TodoData>], more: Bool, loading: Bool
  ) {
    self.labelId = labelId
    self.items = items
    self.more = more
    self.loading = loading
  }
}

/// one entry of a layout section: a thread, a todo, or a bundle of one label's threads and todos.
public enum LayoutEntry<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// a thread with a row of its own.
  case thread(LayoutThread<ThreadData>)
  /// a todo with a row of its own.
  case todo(LayoutTodo<TodoData>)
  /// a bundle.
  case bundle(LayoutBundle<ThreadData, TodoData>)
}

/// one section of a layout: what the app's data says the list holds, in order.
public struct LayoutSection<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// stable section key.
  public let key: String
  /// heading.
  public let title: String
  /// whether the heading offers "Done all".
  public let doneAll: Bool
  /// entries in order.
  public let entries: [LayoutEntry<ThreadData, TodoData>]

  /// a layout section.
  public init(
    key: String, title: String, doneAll: Bool, entries: [LayoutEntry<ThreadData, TodoData>]
  ) {
    self.key = key
    self.title = title
    self.doneAll = doneAll
    self.entries = entries
  }
}

/// a section heading's row.
public struct ListSectionRow: Sendable, Hashable {
  /// row key.
  public let key: String
  /// section key.
  public let section: String
  /// heading.
  public let title: String
  /// whether the heading offers "Done all".
  public let doneAll: Bool
}

/// a thread's or todo's row.
public struct ListItemRow<ItemData: Sendable>: Sendable {
  /// row key.
  public let key: String
  /// thread or todo id.
  public let id: String
  /// section key.
  public let section: String
  /// the open bundle it shows in, or nil for a row of its own.
  public let bundle: String?
  /// the app's own data for the row.
  public let data: ItemData
}

/// a bundle's header row.
public struct ListBundleRow<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// row key.
  public let key: String
  /// the label.
  public let labelId: String
  /// section key.
  public let section: String
  /// all its threads and todos, shown or not, in order.
  public let items: [LayoutItem<ThreadData, TodoData>]
  /// whether it is the open bundle.
  public let open: Bool
  /// whether Gmail has more of its threads.
  public let more: Bool
  /// whether a next page is on its way.
  public let loading: Bool

  /// all its threads, shown or not.
  public var threads: [LayoutThread<ThreadData>] {
    items.compactMap { item in
      if case .thread(let thread) = item { thread } else { nil }
    }
  }

  /// all its todos, shown or not.
  public var todos: [LayoutTodo<TodoData>] {
    items.compactMap { item in
      if case .todo(let todo) = item { todo } else { nil }
    }
  }
}

/// the "Show more" row under an open bundle.
public struct ListMoreRow: Sendable, Hashable {
  /// row key.
  public let key: String
  /// the bundle's label.
  public let labelId: String
  /// section key.
  public let section: String
  /// loaded threads and todos the preview leaves out.
  public let hidden: Int
  /// whether Gmail has more of its threads.
  public let more: Bool
  /// whether a next page is on its way.
  public let loading: Bool
}

/// a row of the list, in visual order.
public enum ListRow<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// a section heading.
  case section(ListSectionRow)
  /// a thread.
  case thread(ListItemRow<ThreadData>)
  /// a todo.
  case todo(ListItemRow<TodoData>)
  /// a bundle's header.
  case bundle(ListBundleRow<ThreadData, TodoData>)
  /// a bundle's "Show more".
  case more(ListMoreRow)

  /// unique row key.
  public var key: String {
    switch self {
    case .section(let row): row.key
    case .thread(let row): row.key
    case .todo(let row): row.key
    case .bundle(let row): row.key
    case .more(let row): row.key
    }
  }

  /// whether the row takes focus: threads, todos and bundles do, headings and "more" don't.
  public var isFocusable: Bool {
    switch self {
    case .thread, .todo, .bundle: true
    case .section, .more: false
    }
  }

  /// whether the row can be selected: threads and todos.
  public var isSelectable: Bool {
    switch self {
    case .thread, .todo: true
    case .section, .bundle, .more: false
    }
  }

  // the open bundle a thread or todo row shows in; nil for other rows and rows of their own.
  fileprivate var itemBundle: String? {
    switch self {
    case .thread(let row): row.bundle
    case .todo(let row): row.bundle
    case .section, .bundle, .more: nil
    }
  }

  fileprivate var isItem: Bool { isSelectable }

  fileprivate var bundleRow: ListBundleRow<ThreadData, TodoData>? {
    if case .bundle(let row) = self { row } else { nil }
  }

  fileprivate var threadRow: ListItemRow<ThreadData>? {
    if case .thread(let row) = self { row } else { nil }
  }
}

/// the open bundle.
public struct OpenBundle<ThreadData: Sendable>: Sendable {
  /// the label.
  public var labelId: String
  /// whether it shows every loaded thread, not just the first `listGroupPreview`.
  public var showAll: Bool
  /// while a page the keyboard asked for loads: the row focus sat on, which new rows follow.
  public var awaiting: String?
  /// its threads as last shown.
  public var threads: [LayoutThread<ThreadData>]
}

/// who moved focus last: the keyboard (it scrolls into view and leaving a bundle closes it) or a
/// pointer.
public enum FocusSource: String, Sendable, Hashable {
  /// keys.
  case keyboard
  /// a pointer or touch.
  case pointer
}

/// where a list action's rows come from.
public enum ListTargetSource: String, Sendable, Hashable {
  /// the open thread.
  case thread
  /// the selection.
  case selection
  /// the focused row.
  case row
}

/// rows an action acts on.
public struct ListTarget: Sendable, Hashable {
  /// the open thread, the selection, or the focused row.
  public let from: ListTargetSource
  /// thread ids.
  public let threads: [String]
  /// todo ids.
  public let todos: [String]
  /// the label of a focused bundle, whose threads `threads` lists and whose todos `todos` does.
  public let bundle: String?

  /// a list target.
  public init(from: ListTargetSource, threads: [String], todos: [String], bundle: String?) {
    self.from = from
    self.threads = threads
    self.todos = todos
    self.bundle = bundle
  }
}

/// work the app does after a step.
public enum ListEffect: Sendable, Hashable {
  /// load the next page of a bundle.
  case loadMore(labelId: String)
  /// apply an action to a target.
  case act(action: String, target: ListTarget)
  /// edit a todo.
  case edit(todoId: String)
}

/// what undo puts back: the rows an action took away and where focus was.
public struct ListUndo: Sendable, Hashable {
  /// row keys taken away.
  public let keys: [String]
  /// where focus was.
  public let focus: String?
}

/// the row the viewport is pinned to, and its offset from the viewport top in pixels.
public struct ListAnchor: Sendable, Hashable {
  /// row key.
  public let key: String
  /// offset from the viewport top in pixels.
  public let offset: Double

  /// a list anchor.
  public init(key: String, offset: Double) {
    self.key = key
    self.offset = offset
  }
}

/// where an applied action came from.
public enum ListActSource: String, Sendable, Hashable {
  /// the focused row.
  case row
  /// the open thread.
  case thread
  /// the selection.
  case selection
  /// a notification.
  case notification
}

/// everything that changes a list.
public enum ListEvent<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// the app's data changed: a refetch, new mail, a bundle's page, pinned or focus mode, todos.
  case layout([LayoutSection<ThreadData, TodoData>])
  /// j or down arrow.
  case next
  /// k or up arrow.
  case previous
  /// enter or o on the focused row.
  case enter
  /// escape: closes the top layer, else steps back one level.
  case back
  /// a click or tap outside the top layer: closes that layer.
  case dismiss
  /// a menu or dropdown opened.
  case openMenu(id: String)
  /// a menu or dropdown closed.
  case closeMenu(id: String)
  /// x: select or unselect the focused row.
  case select
  /// an action key: resolves its target into an `act` effect.
  case command(action: String)
  /// a row took focus (a click, a tap, Tab).
  case focus(key: String, by: FocusSource)
  /// a thread or bundle row was clicked or tapped open (a bundle toggles).
  case tap(key: String)
  /// a row the user just made: focus goes to it, now or once a layout lists it.
  case reveal(key: String)
  /// open a thread from outside the list: a notification, a link.
  case openThread(id: String)
  /// close the open thread.
  case closeThread
  /// close the open bundle.
  case closeBundle
  /// show every loaded thread of the open bundle.
  case showAll
  /// select or unselect one row, or (`range`) every row from the last one picked.
  case pick(key: String, range: Bool)
  /// select every selectable row, or none when all are.
  case pickAll
  /// drop the selection.
  case clearSelection
  /// an action was applied: `removes` are the rows it takes out of this list.
  case act(removes: [String], from: ListActSource, undoable: Bool, clearSelection: Bool)
  /// undo the last action.
  case undo
  /// the undo offer ran out.
  case undoExpired
  /// a write failed and its rows come back.
  case restore(keys: [String])
  /// where the viewport sits, measured just before a layout.
  case anchor(key: String, offset: Double)
  /// another view: nothing carries over but undo.
  case reset
}

/// the threads either side of an open one, which a sideways swipe on it opens.
public struct OpenNeighbors: Sendable, Hashable {
  /// the thread above it, or nil at the top.
  public let previous: String?
  /// the thread below it, or nil at the end.
  public let next: String?
}

/// where the open thread sits in the open bundle: its label and how many loaded threads follow.
public struct OpenBundleTail: Sendable, Hashable {
  /// the bundle's label.
  public let labelId: String
  /// its loaded threads after the open one.
  public let after: Int
}

/// row keys of the list's rows.
public enum ListRowKey {
  static let todoPrefix = "todo:"
  static let bundlePrefix = "bundle:"
  static let sectionPrefix = "section:"
  static let morePrefix = "more:"

  /// a thread's row key: its id.
  public static func thread(_ id: String) -> String { id }

  /// a todo's row key.
  public static func todo(_ id: String) -> String { todoPrefix + id }

  /// a bundle's row key.
  public static func bundle(_ labelId: String) -> String { bundlePrefix + labelId }

  /// a section heading's row key.
  public static func section(_ key: String) -> String { sectionPrefix + key }

  /// the todo a row key names, or nil.
  public static func todoId(_ key: String?) -> String? {
    if let key, JavaScriptText.startsWith(key, todoPrefix) {
      return JavaScriptText.string(key.utf16.dropFirst(todoPrefix.utf16.count))
    } else {
      return nil
    }
  }

  /// the thread a row key names, or nil.
  public static func threadId(_ key: String?) -> String? {
    if let key {
      for prefix in [todoPrefix, bundlePrefix, sectionPrefix, morePrefix]
      where JavaScriptText.startsWith(key, prefix) {
        return nil
      }
      return key
    } else {
      return nil
    }
  }
}

/// the whole list as one value.
public struct ListState<ThreadData: Sendable, TodoData: Sendable>: Sendable {
  /// the layout last given.
  public var layout: [LayoutSection<ThreadData, TodoData>] = []
  /// rows in visual order.
  public var rows: [ListRow<ThreadData, TodoData>] = []
  /// key of the focused row.
  public var focus: String?
  /// who moved focus last.
  public var focusBy: FocusSource?
  /// bumped whenever focus should scroll into view.
  public var reveal = 0
  /// a row focus goes to once a layout lists it (an opened thread or an undone row).
  public var pendingFocus: String?
  /// the open thread.
  public var open: String?
  /// the open bundle.
  public var bundle: OpenBundle<ThreadData>?
  /// the open menu or dropdown, the layer above the open thread and bundle.
  public var menu: String?
  /// selected row keys, in the order picked.
  public var selection: [String] = []
  /// the last row picked one at a time, where a range starts.
  public var selectAnchor: String?
  /// the row the viewport is pinned to.
  public var anchor: ListAnchor?
  /// keys an action took out, hidden until the layout drops them too.
  public var removing: Set<String> = []
  /// what undo puts back.
  public var undo: ListUndo?
  /// work the last step asks of the app.
  public var effect: ListEffect?

  /// an empty list.
  public init() {}

  /// the keys of the rows that take focus, in visual order.
  public var focusableKeys: [String] {
    rows.filter(\.isFocusable).map(\.key)
  }

  /// the keys of the rows that can be selected, in visual order.
  public var selectableKeys: [String] {
    rows.filter(\.isSelectable).map(\.key)
  }

  /// the row with `key`, or nil.
  public func row(_ key: String?) -> ListRow<ThreadData, TodoData>? {
    if let key {
      return rows.first { row in row.key == key }
    } else {
      return nil
    }
  }

  /// the selected thread ids, in the order picked.
  public var selectedThreads: [String] {
    selection.compactMap { key in ListRowKey.threadId(key) }
  }

  /// the selected todo ids, in the order picked.
  public var selectedTodos: [String] {
    selection.compactMap { key in ListRowKey.todoId(key) }
  }

  /// what an action key acts on: the open thread, else the selection, else the focused row.
  public var target: ListTarget? {
    if let open {
      return ListTarget(from: .thread, threads: [open], todos: [], bundle: nil)
    }
    if !selection.isEmpty {
      return ListTarget(
        from: .selection, threads: selectedThreads, todos: selectedTodos, bundle: nil)
    }
    switch row(focus) {
    case .thread(let row):
      return ListTarget(from: .row, threads: [row.id], todos: [], bundle: nil)
    case .todo(let row):
      return ListTarget(from: .row, threads: [], todos: [row.id], bundle: nil)
    case .bundle(let row):
      return ListTarget(
        from: .row, threads: row.threads.map(\.id), todos: row.todos.map(\.id),
        bundle: row.labelId)
    default:
      return nil
    }
  }

  /// the threads before and after the open thread, in visual order.
  ///
  /// inside the open bundle when it shows there, else among the list's own thread rows. Both nil
  /// with no thread open or its row not listed.
  public var openNeighbors: OpenNeighbors {
    guard let openId = open, let openRow = row(ListRowKey.thread(openId))?.threadRow else {
      return OpenNeighbors(previous: nil, next: nil)
    }
    let peers = rows.compactMap { row in
      row.threadRow.flatMap { thread in thread.bundle == openRow.bundle ? thread.id : nil }
    }
    let at = peers.firstIndex(of: openRow.id) ?? -1
    return OpenNeighbors(
      previous: at - 1 >= 0 && at - 1 < peers.count ? peers[at - 1] : nil,
      next: at + 1 >= 0 && at + 1 < peers.count ? peers[at + 1] : nil)
  }

  /// how near the open thread is to the end of the bundle it shows in, so the next page is
  /// fetched before a swipe runs out of threads; nil with no thread open in a bundle.
  public var openBundleTail: OpenBundleTail? {
    guard let openId = open, let openRow = row(ListRowKey.thread(openId))?.threadRow,
      let labelId = openRow.bundle
    else { return nil }
    guard let header = rows.compactMap(\.bundleRow).first(where: { row in row.labelId == labelId })
    else { return nil }
    let threads = header.threads
    let at = threads.firstIndex { thread in thread.id == openRow.id } ?? -1
    return OpenBundleTail(labelId: labelId, after: threads.count - at - 1)
  }

  /// the list after `event`: the one transition every input goes through.
  ///
  /// A step applies the event, then rebuilds the rows from the last layout and repairs whatever
  /// pointed at a row that is gone: focus moves to the next row in visual order, else the
  /// previous; an open thread whose row left closes; selection and the scroll anchor keep only
  /// rows that exist. `effect` carries the work the step asks of the app (a page to load, an
  /// action to apply, a todo to edit) and is nil after any step that asks none.
  ///
  /// ```swift
  /// var list = ListState<Thread, Todo>().step(.layout(sections))
  /// list = list.step(.next)
  /// ```
  public func step(_ event: ListEvent<ThreadData, TodoData>) -> Self {
    var cleared = self
    cleared.effect = nil
    return ListStateRules.settle(before: self, next: ListStateRules.apply(cleared, event))
  }

  /// every way the state breaks the list's rules (design.md, "The list"); empty when it keeps
  /// them all.
  public var problems: [String] {
    ListStateRules.problems(self)
  }
}

private enum ListStateRules {
  typealias Row<ThreadData: Sendable, TodoData: Sendable> = ListRow<ThreadData, TodoData>

  // the first key after `key` in `order` that `alive` keeps, else the last one before it.
  static func survivor(_ order: [String], _ key: String, alive: (String) -> Bool) -> String? {
    guard let index = order.firstIndex(of: key) else { return nil }
    for candidate in order[(index + 1)...] where alive(candidate) {
      return candidate
    }
    for candidate in order[..<index].reversed() where alive(candidate) {
      return candidate
    }
    return nil
  }

  // every key the layout holds anywhere, rows or not: threads (in bundles too), todos, bundles.
  static func layoutKeys<ThreadData, TodoData>(
    _ layout: [LayoutSection<ThreadData, TodoData>]
  ) -> Set<String> {
    var keys = Set<String>()
    for section in layout {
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

  // the row of a thread or todo, on its own (`bundle` nil) or inside the open bundle.
  static func itemRow<ThreadData, TodoData>(
    _ item: LayoutItem<ThreadData, TodoData>, section: String, bundle: String?
  ) -> Row<ThreadData, TodoData> {
    switch item {
    case .thread(let thread):
      .thread(
        ListItemRow(
          key: item.rowKey, id: thread.id, section: section, bundle: bundle, data: thread.data))
    case .todo(let todo):
      .todo(
        ListItemRow(
          key: item.rowKey, id: todo.id, section: section, bundle: bundle, data: todo.data))
    }
  }

  // whether `row` is a thread or todo shown inside the open bundle of `labelId`.
  static func insideBundle<ThreadData, TodoData>(
    _ row: Row<ThreadData, TodoData>?, _ labelId: String?
  ) -> Bool {
    if let row, row.isItem, let labelId {
      return row.itemBundle == labelId
    } else {
      return false
    }
  }

  // the rows a layout makes, given the open bundle and the rows on their way out. Each thread and
  // todo shows once, where it first appears; a heading shows only over rows.
  static func build<ThreadData, TodoData>(
    _ layout: [LayoutSection<ThreadData, TodoData>], bundle: OpenBundle<ThreadData>?,
    removing: Set<String>, open: String?
  ) -> (rows: [Row<ThreadData, TodoData>], bundle: OpenBundle<ThreadData>?) {
    var seen = Set<String>()
    var rows: [Row<ThreadData, TodoData>] = []
    var openBundle: OpenBundle<ThreadData>?
    // a row key, unless shown already or on its way out.
    func take(_ key: String) -> Bool {
      if seen.contains(key) || removing.contains(key) {
        return false
      } else {
        seen.insert(key)
        return true
      }
    }
    for section in layout {
      var sectionRows: [Row<ThreadData, TodoData>] = []
      for entry in section.entries {
        let item: LayoutItem<ThreadData, TodoData>?
        switch entry {
        case .thread(let thread): item = .thread(thread)
        case .todo(let todo): item = .todo(todo)
        case .bundle: item = nil
        }
        if let item {
          if take(item.rowKey) {
            sectionRows.append(itemRow(item, section: section.key, bundle: nil))
          }
          continue
        }
        guard case .bundle(let entryBundle) = entry else { continue }
        let key = ListRowKey.bundle(entryBundle.labelId)
        if seen.contains(key) { continue }
        seen.insert(key)
        let isOpen = bundle?.labelId == entryBundle.labelId
        let items = entryBundle.items.filter { item in take(item.rowKey) }
        if items.isEmpty && !(isOpen && (entryBundle.more || entryBundle.loading)) {
          continue
        }
        let header = ListBundleRow(
          key: key, labelId: entryBundle.labelId, section: section.key, items: items,
          open: isOpen, more: entryBundle.more, loading: entryBundle.loading)
        sectionRows.append(.bundle(header))
        guard isOpen, let bundle else { continue }
        let threads = header.threads
        let holdsOpen = open.map { openId in threads.contains { thread in thread.id == openId } }
        let showAll = bundle.showAll || holdsOpen == true
        openBundle = OpenBundle(
          labelId: bundle.labelId, showAll: showAll, awaiting: bundle.awaiting, threads: threads)
        let shown = showAll ? items : Array(items.prefix(listGroupPreview))
        for item in shown {
          sectionRows.append(itemRow(item, section: section.key, bundle: entryBundle.labelId))
        }
        let hidden = items.count - shown.count
        if hidden > 0 || entryBundle.more || entryBundle.loading {
          sectionRows.append(
            .more(
              ListMoreRow(
                key: ListRowKey.morePrefix + entryBundle.labelId, labelId: entryBundle.labelId,
                section: section.key, hidden: hidden, more: entryBundle.more,
                loading: entryBundle.loading)))
        }
      }
      if !sectionRows.isEmpty {
        rows.append(
          .section(
            ListSectionRow(
              key: ListRowKey.section(section.key), section: section.key, title: section.title,
              doneAll: section.doneAll)))
        rows.append(contentsOf: sectionRows)
      }
    }
    return (rows, openBundle)
  }

  // the state with its rows rebuilt and everything that points at rows made to point at rows that
  // exist: focus (to the next row, else the previous), the open thread, selection, the anchor.
  static func settle<ThreadData, TodoData>(
    before: ListState<ThreadData, TodoData>, next: ListState<ThreadData, TodoData>
  ) -> ListState<ThreadData, TodoData> {
    let built = build(next.layout, bundle: next.bundle, removing: next.removing, open: next.open)
    let rows = built.rows
    let keys = Set(rows.map(\.key))
    let focusable = Set(rows.filter(\.isFocusable).map(\.key))
    let beforeFocusable = before.rows.filter(\.isFocusable).map(\.key)
    var focus = next.focus
    var pendingFocus = next.pendingFocus
    var open = next.open
    var reveal = next.reveal
    var focusBy = next.focusBy
    var effect = next.effect
    var bundle = built.bundle

    // an open thread whose row left closes; focus goes where its row was.
    if let openId = open, !keys.contains(openId), pendingFocus != openId {
      if focus == nil || focus == openId { focus = openId }
      open = nil
    }
    // a row waited for that came back inside a closed bundle is found at the bundle.
    if let pending = pendingFocus, pending != open, !focusable.contains(pending) {
      let holder = rows.compactMap(\.bundleRow).first { row in
        !row.open && row.items.contains { item in item.rowKey == pending }
      }
      if let holder { pendingFocus = holder.key }
    }
    if let pending = pendingFocus, focusable.contains(pending) {
      focus = pending
      pendingFocus = nil
      reveal += 1
    }
    if let current = bundle, let awaiting = current.awaiting {
      let known = Set((before.bundle?.threads ?? []).map(\.id))
      let bundleRow = rows.compactMap(\.bundleRow).first { row in row.labelId == current.labelId }
      // the page lands after the bundle's last known thread, which may come before the row focus
      // left (an older todo the page's threads sort above); new mail at the bundle's top doesn't
      // count.
      let inside = rows.filter { row in insideBundle(row, current.labelId) }
      let left = inside.firstIndex { row in row.key == awaiting } ?? -1
      let lastKnown =
        inside.lastIndex { row in
          row.threadRow.map { thread in known.contains(thread.id) } ?? false
        } ?? -1
      let from = left == -1 || lastKnown == -1 ? max(left, lastKnown) : min(left, lastKnown)
      let fresh = inside[(from + 1)...].first { row in
        row.threadRow.map { thread in !known.contains(thread.id) } ?? false
      }
      if let fresh {
        focus = fresh.key
        reveal += 1
        bundle?.awaiting = nil
      } else if let bundleRow, !bundleRow.loading,
        !bundleRow.more || loadingBefore(before, current.labelId)
      {
        // gmail has no more, or a page came and brought nothing to show.
        focus = focusable.contains(awaiting) ? awaiting : focus
        bundle?.awaiting = nil
      }
    }
    if let lost = focus, !focusable.contains(lost) {
      focus = survivor(beforeFocusable, lost) { key in focusable.contains(key) }
      // inside an open bundle focus stays in it: its next thread (one shown in the lost one's
      // place counts), else, once Gmail is known to have no more, its previous one.
      let near: (next: String?, previous: String?)? =
        if let current = bundle, bundleIn(before.rows, lost) == current.labelId {
          bundleNeighbors(before, rows, lost: lost, labelId: current.labelId)
        } else {
          nil
        }
      if let nearNext = near?.next, bundleIn(rows, focus) != bundle?.labelId {
        focus = nearNext
      }
      // the open bundle's last shown thread went while Gmail has more: focus waits on its header
      // for the next page rather than leaving the bundle.
      let header =
        bundle.flatMap { current in
          rows.compactMap(\.bundleRow).first { row in row.labelId == current.labelId }
        }
      if let current = bundle, current.awaiting == nil, let header, header.more,
        bundleIn(before.rows, lost) == current.labelId,
        !rows.contains(where: { row in row.key == focus && insideBundle(row, current.labelId) })
      {
        focus = header.key
        reveal += 1
        bundle = OpenBundle(
          labelId: current.labelId, showAll: true, awaiting: lost, threads: current.threads)
        if !header.loading {
          effect = .loadMore(labelId: current.labelId)
        }
      } else if let nearPrevious = near?.previous, bundleIn(rows, focus) != bundle?.labelId {
        focus = nearPrevious
      }
    }
    if let current = bundle, current.awaiting != nil, focus != ListRowKey.bundle(current.labelId) {
      bundle?.awaiting = nil
    }
    if focus == nil { focusBy = nil }
    // focus outside the open bundle, by any route, closes it.
    if let current = bundle, bundleIn(rows, focus) != current.labelId {
      let shut = current.labelId
      var closed = next
      closed.focus = focus
      closed.focusBy = focusBy
      closed.reveal = reveal
      closed.pendingFocus = pendingFocus
      closed.effect = effect
      closed.bundle = nil
      closed.open = open != nil && bundleIn(rows, open) == shut ? nil : open
      return settle(before: before, next: closed)
    }
    // rows a refetch dropped are gone for good; the ones still listed stay hidden until it does.
    let listed = layoutKeys(next.layout)
    let selectable = Set(rows.filter(\.isSelectable).map(\.key))
    var anchor = next.anchor
    if let current = anchor, !keys.contains(current.key) {
      let moved = survivor(before.rows.map(\.key), current.key) { key in keys.contains(key) }
      anchor = moved.map { key in ListAnchor(key: key, offset: current.offset) }
    }
    var result = next
    result.rows = rows
    result.focus = focus
    result.focusBy = focusBy
    result.reveal = reveal
    result.pendingFocus = pendingFocus
    result.open = open
    result.bundle = bundle
    result.effect = effect
    result.selection = next.selection.filter { key in selectable.contains(key) }
    result.selectAnchor = next.selectAnchor.flatMap { key in selectable.contains(key) ? key : nil }
    result.anchor = anchor
    result.removing = next.removing.filter { key in listed.contains(key) }
    return result
  }

  // the threads of bundle `labelId` around `lost` that `rows` shows: the first after the last one
  // kept before it (one newly shown in its place included), and that last one kept before it.
  static func bundleNeighbors<ThreadData, TodoData>(
    _ before: ListState<ThreadData, TodoData>, _ rows: [Row<ThreadData, TodoData>],
    lost: String, labelId: String
  ) -> (next: String?, previous: String?) {
    var shown: [String: Int] = [:]
    for (index, row) in rows.enumerated() { shown[row.key] = index }
    let at = before.rows.firstIndex { row in row.key == lost } ?? -1
    var previous: String?
    var index = at - 1
    while index >= 0 && previous == nil {
      let key = before.rows[index].key
      if let now = shown[key], insideBundle(rows[now], labelId) { previous = key }
      index -= 1
    }
    let floor = shown[previous ?? ListRowKey.bundle(labelId)] ?? -1
    let next =
      floor == -1
      ? nil
      : rows[(floor + 1)...].first { row in insideBundle(row, labelId) && row.key != lost }
    return (next?.key, previous)
  }

  // whether the open bundle's row showed a page on its way before this step.
  static func loadingBefore<ThreadData, TodoData>(
    _ before: ListState<ThreadData, TodoData>, _ labelId: String
  ) -> Bool {
    before.rows.contains { row in
      row.bundleRow.map { bundle in bundle.labelId == labelId && bundle.loading } ?? false
    }
  }

  // the bundle in `rows` holding `key` (its header, a shown thread or its "more" row), or nil.
  static func bundleIn<ThreadData, TodoData>(
    _ rows: [Row<ThreadData, TodoData>], _ key: String?
  ) -> String? {
    guard let key, let row = rows.first(where: { row in row.key == key }) else { return nil }
    switch row {
    case .bundle(let bundle): return bundle.labelId
    case .more(let more): return more.labelId
    case .thread(let thread): return thread.bundle
    case .todo(let todo): return todo.bundle
    case .section: return nil
    }
  }

  // the label of the bundle that lists thread `id`, open or closed, or nil.
  static func bundleListing<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, _ id: String
  ) -> String? {
    state.rows.compactMap(\.bundleRow).first { row in
      row.threads.contains { thread in thread.id == id }
    }?.labelId
  }

  static func openBundle<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, _ labelId: String
  ) -> OpenBundle<ThreadData> {
    let row = state.rows.compactMap(\.bundleRow).first { row in row.labelId == labelId }
    return OpenBundle(labelId: labelId, showAll: false, awaiting: nil, threads: row?.threads ?? [])
  }

  // focus moved by keys to `key`: it scrolls into view, a bundle it leaves closes, and an open
  // thread gives way to the thread focus lands on.
  static func keyFocus<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, _ key: String
  ) -> ListState<ThreadData, TodoData> {
    let left =
      state.bundle.map { bundle in
        bundleIn(state.rows, state.focus) == bundle.labelId
          && bundleIn(state.rows, key) != bundle.labelId
      } ?? false
    var result = state
    if let open = state.open, open != key {
      if case .thread = state.row(key) {
        result.open = key
      } else {
        result.open = nil
      }
    }
    result.focus = key
    result.focusBy = .keyboard
    result.reveal = state.reveal + 1
    result.pendingFocus = nil
    if left { result.bundle = nil }
    return result
  }

  static func apply<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, _ event: ListEvent<ThreadData, TodoData>
  ) -> ListState<ThreadData, TodoData> {
    var result = state
    switch event {
    case .layout(let sections):
      result.layout = sections
      return result
    case .next, .previous:
      let forward: Bool
      if case .next = event { forward = true } else { forward = false }
      return move(state, forward: forward)
    case .enter:
      switch state.row(state.focus) {
      case .bundle(let row):
        return toggleBundle(state, row.labelId)
      case .todo(let row):
        result.effect = .edit(todoId: row.id)
        return result
      case .thread(let row):
        if state.open == row.key {
          return state
        } else {
          return openThread(state, row.id)
        }
      default:
        return state
      }
    case .back:
      if state.menu != nil {
        result.menu = nil
      } else if let open = state.open {
        result.open = nil
        result.focus = open
        result.focusBy = .keyboard
        result.pendingFocus = nil
      } else if !state.selection.isEmpty {
        result.selection = []
        result.selectAnchor = nil
      } else if state.bundle != nil {
        return closeBundle(state)
      } else if state.focus != nil {
        result.focus = nil
        result.focusBy = nil
        result.pendingFocus = nil
      }
      return result
    case .select:
      if let row = state.row(state.focus), row.isSelectable {
        result.selection = Selection.toggleSelected(state.selection, row.key)
        result.selectAnchor = row.key
        return result
      } else {
        return state
      }
    case .command(let action):
      if let target = state.target {
        result.effect = .act(action: action, target: target)
        return result
      } else {
        return state
      }
    case .focus(let key, let by):
      guard let row = state.row(key), row.isFocusable, state.focus != key else { return state }
      // tab is the keyboard too: leaving the open bundle closes it. Neither opens a thread.
      let left =
        by == .keyboard
        && (state.bundle.map { bundle in
          bundleIn(state.rows, state.focus) == bundle.labelId
            && bundleIn(state.rows, key) != bundle.labelId
        } ?? false)
      result.focus = key
      result.focusBy = by
      result.pendingFocus = nil
      result.open = state.open == key ? state.open : nil
      if left { result.bundle = nil }
      return result
    case .reveal(let key):
      guard let row = state.row(key) else {
        result.open = nil
        result.pendingFocus = key
        return result
      }
      if !row.isFocusable {
        return state
      } else {
        var focused = keyFocus(state, key)
        focused.focusBy = .pointer
        return focused
      }
    case .tap(let key):
      guard let row = state.row(key) else { return state }
      // a tap outside the top layer closes that layer rather than acting.
      if state.menu != nil {
        result.menu = nil
        return result
      }
      if let bundle = state.bundle, bundleIn(state.rows, row.key) != bundle.labelId {
        if state.open != nil {
          return apply(state, .closeThread)
        } else {
          var closed = closeBundle(state)
          closed.focusBy = .pointer
          return closed
        }
      }
      switch row {
      case .bundle(let bundle):
        var toggled = toggleBundle(state, bundle.labelId)
        toggled.focusBy = .pointer
        return toggled
      case .todo:
        return apply(state, .focus(key: row.key, by: .pointer))
      case .thread(let thread):
        var opened = openThread(state, thread.id)
        opened.focusBy = .pointer
        return opened
      default:
        return state
      }
    case .openThread(let id):
      return openThread(state, id)
    case .closeThread:
      guard let open = state.open else { return state }
      result.open = nil
      result.focus = state.row(open) == nil ? state.focus : open
      result.pendingFocus = state.pendingFocus == open ? nil : state.pendingFocus
      return result
    case .closeBundle:
      return state.bundle == nil ? state : closeBundle(state)
    case .dismiss:
      if state.menu != nil {
        result.menu = nil
        return result
      } else if state.open != nil {
        return apply(state, .closeThread)
      } else {
        return closeBundle(state)
      }
    case .openMenu(let id):
      result.menu = id
      return result
    case .closeMenu(let id):
      if state.menu == id { result.menu = nil }
      return result
    case .showAll:
      result.bundle?.showAll = true
      return result
    case .pick(let key, let range):
      guard let row = state.row(key), row.isSelectable else { return state }
      result.selection =
        range
        ? Selection.selectRange(
          state.selection, order: state.selectableKeys, anchor: state.selectAnchor, id: row.key)
        : Selection.toggleSelected(state.selection, row.key)
      result.selectAnchor = row.key
      return result
    case .pickAll:
      let all = state.selectableKeys
      let every = !all.isEmpty && all.allSatisfy { key in state.selection.contains(key) }
      result.selection = every ? [] : all
      result.selectAnchor = nil
      return result
    case .clearSelection:
      result.selection = []
      result.selectAnchor = nil
      return result
    case .act(let removesKeys, let from, let undoable, let clearSelection):
      let listed = layoutKeys(state.layout)
      let shown = Set(state.rows.map(\.key))
      // a bundle goes with its threads and todos: it shows again when Gmail has more of them.
      let removes =
        removesKeys
        .flatMap { key in
          if case .bundle(let bundle) = state.row(key) {
            bundle.items.map(\.rowKey)
          } else {
            [key]
          }
        }
        .filter { key in
          (ListRowKey.threadId(key) != nil || ListRowKey.todoId(key) != nil)
            && (listed.contains(key) || shown.contains(key))
        }
      let closes = state.open.map { open in removes.contains(open) } ?? false
      result.removing = state.removing.union(removes)
      result.open = closes ? nil : state.open
      result.focus = closes ? state.open : state.focus
      if let pending = state.pendingFocus, removes.contains(pending) {
        result.pendingFocus = nil
      }
      if from == .selection && clearSelection { result.selection = [] }
      if undoable {
        result.undo = ListUndo(keys: removes, focus: closes ? state.open : state.focus)
      }
      return result
    case .undo:
      guard let undo = state.undo else { return state }
      if undo.keys.isEmpty {
        result.undo = nil
        return result
      }
      let back = Set(undo.keys)
      let target =
        if let focus = undo.focus,
          back.contains(focus) || layoutKeys(state.layout).contains(focus)
        {
          focus
        } else {
          undo.keys[0]
        }
      result.removing = state.removing.subtracting(back)
      result.pendingFocus = target
      result.focusBy = .keyboard
      // focus goes back to the row undone, so a thread open elsewhere closes.
      result.open = state.open == target ? state.open : nil
      result.undo = nil
      return result
    case .undoExpired:
      result.undo = nil
      return result
    case .restore(let keys):
      result.removing = state.removing.subtracting(keys)
      return result
    case .anchor(let key, let offset):
      result.anchor = ListAnchor(key: key, offset: offset)
      return result
    case .reset:
      var fresh = ListState<ThreadData, TodoData>()
      fresh.layout = state.layout
      fresh.undo = state.undo
      fresh.reveal = state.reveal
      return fresh
    }
  }

  // j and k: the next or previous focusable row, paging the open bundle at its end.
  static func move<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, forward: Bool
  ) -> ListState<ThreadData, TodoData> {
    let order = state.focusableKeys
    if order.isEmpty { return state }
    let index = state.focus.flatMap { focus in order.firstIndex(of: focus) } ?? -1
    let row = state.row(state.focus)
    if let bundle = state.bundle, bundle.awaiting != nil, forward {
      // still waiting: ask again unless a page is already on its way.
      if let header = state.row(ListRowKey.bundle(bundle.labelId))?.bundleRow, !header.loading,
        header.more
      {
        var result = state
        result.effect = .loadMore(labelId: bundle.labelId)
        return result
      } else {
        return state
      }
    }
    if forward, let bundle = state.bundle, let row {
      let inBundle = state.rows.filter { candidate in insideBundle(candidate, bundle.labelId) }
      let last = inBundle.last
      let header = state.rows.first { candidate in
        candidate.bundleRow?.labelId == bundle.labelId
      }
      let atEnd =
        (last.map { last in last.key == row.key } ?? false)
        || (last == nil && header?.key == row.key)
      if atEnd, let header = header?.bundleRow {
        if header.items.count > inBundle.count {
          var widened = state
          widened.bundle?.showAll = true
          let shown = settle(before: state, next: widened)
          return keyFocus(shown, header.items[inBundle.count].rowKey)
        }
        if header.more {
          var result = keyFocus(state, header.key)
          var waiting = bundle
          waiting.showAll = true
          waiting.awaiting = row.key
          result.bundle = waiting
          result.effect = header.loading ? nil : .loadMore(labelId: bundle.labelId)
          return result
        }
      }
    }
    let at =
      index == -1
      ? (forward ? 0 : order.count - 1)
      : min(order.count - 1, max(0, index + (forward ? 1 : -1)))
    let key = order[at]
    if key == state.focus {
      var result = state
      result.focusBy = .keyboard
      result.reveal = state.reveal + 1
      return result
    } else {
      return keyFocus(state, key)
    }
  }

  static func openThread<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, _ id: String
  ) -> ListState<ThreadData, TodoData> {
    let key = ListRowKey.thread(id)
    let holder = bundleListing(state, id)
    var bundle = state.bundle
    if let holder {
      if bundle?.labelId != holder {
        var opened = openBundle(state, holder)
        opened.showAll = true
        bundle = opened
      }
    } else {
      bundle = nil
    }
    let listed = state.rows.contains { row in row.key == key } || holder != nil
    var result = state
    result.open = id
    result.bundle = bundle
    result.focus = listed ? key : state.focus
    result.pendingFocus = listed ? nil : key
    return result
  }

  static func toggleBundle<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>, _ labelId: String
  ) -> ListState<ThreadData, TodoData> {
    let key = ListRowKey.bundle(labelId)
    if state.bundle?.labelId == labelId {
      var closed = closeBundle(state)
      closed.open = nil
      closed.focus = key
      return closed
    } else {
      var result = state
      result.open = nil
      result.bundle = openBundle(state, labelId)
      result.focus = key
      result.pendingFocus = nil
      return result
    }
  }

  // close the open bundle (and a thread open in it); focus inside it goes to its header.
  static func closeBundle<ThreadData, TodoData>(
    _ state: ListState<ThreadData, TodoData>
  ) -> ListState<ThreadData, TodoData> {
    guard let bundle = state.bundle else { return state }
    let inside = bundleIn(state.rows, state.focus) == bundle.labelId
    let openInside = state.open.map { open in bundleIn(state.rows, open) == bundle.labelId }
    var result = state
    result.bundle = nil
    if openInside == true { result.open = nil }
    if inside { result.focus = ListRowKey.bundle(bundle.labelId) }
    return result
  }

  static func problems<ThreadData, TodoData>(_ state: ListState<ThreadData, TodoData>) -> [String] {
    var problems: [String] = []
    let keys = state.rows.map(\.key)
    let keySet = Set(keys)
    if keySet.count != keys.count { problems.append("a row key repeats") }
    let focusable = Set(state.focusableKeys)
    let selectable = Set(state.selectableKeys)
    let focusText = state.focus ?? "null"
    if let focus = state.focus, !focusable.contains(focus) {
      problems.append("focus \(focus) is not a row that takes focus")
    }
    if let pending = state.pendingFocus, keySet.contains(pending) {
      problems.append("pending focus \(pending) is already listed")
    }
    if let open = state.open, state.focus != open, state.pendingFocus != open {
      problems.append("open thread \(open) doesn't hold focus")
    }
    if let open = state.open, keySet.contains(open), state.row(open)?.threadRow == nil {
      problems.append("open \(open) is not a thread row")
    }
    if Set(state.selection).count != state.selection.count {
      problems.append("selection repeats a row")
    }
    for key in state.selection where !selectable.contains(key) {
      problems.append("selected \(key) is not a row")
    }
    for key in state.removing.sorted() where keySet.contains(key) {
      problems.append("\(key) shows while on its way out")
    }
    if let anchor = state.anchor, !keySet.contains(anchor.key) {
      problems.append("anchor \(anchor.key) is not a row")
    }
    // one place per thread and per todo.
    var placeOrder: [String] = []
    var places: [String: Int] = [:]
    func count(_ key: String) {
      if places[key] == nil { placeOrder.append(key) }
      places[key, default: 0] += 1
    }
    for row in state.rows {
      switch row {
      case .thread, .todo:
        if row.itemBundle == nil { count(row.key) }
      case .bundle(let bundle):
        for item in bundle.items { count(item.rowKey) }
      case .section, .more:
        break
      }
    }
    for key in placeOrder {
      if let times = places[key], times > 1 { problems.append("\(key) shows in \(times) places") }
    }
    let openRows = state.rows.compactMap(\.bundleRow).filter(\.open)
    if openRows.count > 1 { problems.append("more than one bundle is open") }
    if let bundle = state.bundle {
      let index = state.rows.firstIndex { row in row.bundleRow?.labelId == bundle.labelId }
      if let index, let header = state.rows[index].bundleRow, header.open {
        // its shown threads and todos follow its header, in its order.
        var at = index + 1
        for item in header.items {
          guard at < state.rows.count, state.rows[at].key == item.rowKey else { break }
          at += 1
        }
        for row in state.rows[min(at, state.rows.count)...]
        where insideBundle(row, bundle.labelId) {
          problems.append("\(row.key) is apart from its bundle")
        }
      } else {
        problems.append("open bundle \(bundle.labelId) has no open row")
      }
      if bundleIn(state.rows, state.focus) != bundle.labelId {
        problems.append("focus \(focusText) is outside open bundle \(bundle.labelId)")
      }
      if bundle.awaiting != nil && state.focus != ListRowKey.bundle(bundle.labelId) {
        problems.append("focus left the header of a bundle loading for it")
      }
    } else if !openRows.isEmpty {
      problems.append("a bundle row is open with no open bundle")
    }
    for row in state.rows {
      if let rowBundle = row.itemBundle, rowBundle != state.bundle?.labelId {
        problems.append("\(row.key) shows inside closed bundle \(rowBundle)")
      }
    }
    // a heading heads at least one row.
    for (index, row) in state.rows.enumerated() {
      guard case .section = row else { continue }
      let after = index + 1 < state.rows.count ? state.rows[index + 1] : nil
      if after == nil {
        problems.append("heading \(row.key) heads nothing")
      } else if case .section = after {
        problems.append("heading \(row.key) heads nothing")
      }
    }
    return problems
  }
}
