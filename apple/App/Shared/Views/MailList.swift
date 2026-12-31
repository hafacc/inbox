import InboxCore
import SwiftUI

/// what a snooze sheet is for: a thread, a todo, the selected rows, or a bundle's threads and
/// todos.
enum SnoozeTarget: Identifiable {
  /// a thread, by id.
  case thread(String, title: String)
  /// a todo, by id.
  case todo(String, title: String)
  /// selected threads and todos, by id.
  case rows(threads: [String], todos: [String], title: String)
  /// a bundle's loaded threads and its todos, by its label and their ids.
  case bundle(String, threads: [String], todos: [String], title: String)

  /// the sheet's key.
  var id: String {
    switch self {
    case .thread(let id, _): "thread:\(id)"
    case .todo(let id, _): "todo:\(id)"
    case .rows(let threads, let todos, _): "rows:\((threads + todos).joined(separator: ","))"
    case .bundle(let labelId, _, _, _): "bundle:\(labelId)"
    }
  }

  /// the line under the sheet's heading.
  var title: String {
    switch self {
    case .thread(_, let title), .todo(_, let title), .rows(_, _, let title),
      .bundle(_, _, _, let title):
      title
    }
  }
}

/// what the list asks of the screen around it.
struct ListActions {
  /// open a thread.
  var open: (String) -> Void
  /// open a thread's draft in the composer.
  var openDraft: (String) -> Void
  /// open the snooze sheet.
  var snooze: (SnoozeTarget) -> Void
  /// choose a thread's labels.
  var label: (String) -> Void
  /// run a search in place of what is shown.
  var search: (String) -> Void
  /// open Filter mail like this for a sender; nil leaves it out.
  var filter: ((String) -> Void)? = nil
  /// open a label's settings, by label id; nil while there is no such screen.
  var labelSettings: ((String) -> Void)? = nil
}

/// the zoom from a thread's row into its open screen: the namespace the list screens share with
/// the thread, and the list its rows belong to, so a thread listed both in search and under it
/// zooms from the one it opened from.
struct ThreadZoom {
  /// the namespace the rows and the thread screen share.
  var namespace: Namespace.ID
  /// whether the rows are search's.
  var search: Bool

  /// the zoom source id of the row of thread `threadId`.
  func sourceId(_ threadId: String) -> String { (search ? "search:" : "list:") + threadId }
}

extension EnvironmentValues {
  /// the zoom thread rows open their threads with; nil where rows don't zoom.
  @Entry var threadZoom: ThreadZoom?
}

/// a list of rows in sections in a system `List`, as Android's `ThreadList`.
///
/// The rows are those InboxCore's `ListState` lays out (`ListController`). Rows swipe rightward to
/// snooze and leftward to mark done (InboxCore's `Swipe` decides what), with more actions under a
/// short swipe; a long press opens the row's context menu with all of its actions, the avatar
/// selects, and in edit mode the list's own checkmarks select. A bundle shows as one row that opens
/// its own screen; that screen is this list given `bundle`, showing the open bundle's threads and
/// todos.
struct MailList: View {
  /// the session's mail.
  @Bindable var model: MailModel
  /// the list's use: open bundle, selection, open thread.
  var list: ListController
  /// the sections shown, with the bundles' paging.
  var supply: ListSupply
  /// the list they are of.
  var view: MailView
  /// what rows ask of the screen.
  var actions: ListActions
  /// the open bundle whose own screen this is, by label id; nil for the whole list.
  var bundle: String? = nil
  /// this device's new messages not in Gmail yet, shown first in Drafts.
  var localOnly: [LocalDraft] = []
  /// how many rows focus mode hides, said at the list's foot; 0 says nothing.
  var focusHidden = 0
  /// how many todos the Todos view leaves out until more are asked for.
  var todosHidden = 0
  /// shows the next page of todos.
  var onMoreTodos: () -> Void = {}
  @State private var endsShown: Set<String> = []
  @State private var probes = TodoTextProbes()
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.paper) private var paper
  @Environment(\.editMode) private var editMode
  @Environment(\.threadZoom) private var zoom

  private var editing: Bool { editMode?.wrappedValue.isEditing == true }

  // rows that take no selection are indented as far as the selection circle pushes the others,
  // with no circle, as UIKit's cells that indent while editing, so every row's mark and text
  // line up.
  private var editIndent: CGFloat { editing ? Self.circleIndent(typeSize) : 0 }

  // how far edit mode's selection circle pushes a row's content at each text size, as measured
  // on iPhone; SwiftUI doesn't say, and the circle doesn't grow evenly with the text.
  private static func circleIndent(_ size: DynamicTypeSize) -> CGFloat {
    switch size {
    case .xSmall: 36.67
    case .small: 37.67
    case .medium: 39
    case .large: 40
    case .xLarge: 42.33
    case .xxLarge: 44.33
    case .xxxLarge: 47.67
    case .accessibility1: 50.33
    case .accessibility2: 55.5
    case .accessibility3: 53.67
    case .accessibility4: 61
    case .accessibility5: 66
    @unknown default: 40
    }
  }

  var body: some View {
    let state = list.shown(supply)
    let groups = Self.groups(state, bundle: bundle)
    ScrollViewReader { proxy in
      List(selection: selection) {
        if !localOnly.isEmpty {
          Section {
            ForEach(localOnly, id: \.draft.localId) { draft in
              LocalDraftRow(draft: draft) {
                model.sending.openLocalDraft(draft.draft.localId)
              }
              .padding(.leading, editIndent)
              .listRowBackground(paper.card)
              .selectionDisabled()
            }
          } header: {
            SectionHeader(title: "Not in Gmail yet")
          }
        }
        ForEach(groups) { group in
          Section {
            ForEach(group.rows, id: \.key) { row in
              rowView(row, state: state)
            }
          } header: {
            if let header = group.header {
              SectionHeader(
                title: sectionTitle(header, state: state),
                doneAll: header.doneAll ? { doneSection(header.section) } : nil)
            }
          } footer: {
            if let bundle {
              // the bundle's end in view lets it fetch its next page once threads leave.
              Color.clear.frame(height: 1)
                .onAppear { endsShown.insert(bundle) }
                .onDisappear { endsShown.remove(bundle) }
            }
          }
        }
        if bundle == nil { foot }
      }
      .listStyle(.plain)
      .swipeRowsContainer(closing: editing)
      .scrollContentBackground(.hidden)
      // the rows' lighter card stands out on the page, as Android's cards do.
      .background(paper.page)
      .tint(paper.accent)
      .onChange(of: supply, initial: true) { _, now in list.supply(now) }
      .onChange(of: list.state.reveal) { _, _ in
        if let focus = list.state.focus {
          withAnimation { proxy.scrollTo(focus, anchor: .center) }
        }
      }
      .onChange(of: model.revealTodoId) { _, id in
        guard let id else { return }
        Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(100))
          withAnimation { proxy.scrollTo(ListRowKey.todo(id), anchor: .center) }
          if model.revealTodoId == id { model.revealTodoId = nil }
        }
      }
      // a thread swiped to while open is put on screen, so closing it zooms back into its row.
      .onChange(of: list.state.open) { _, open in
        if let open { proxy.scrollTo(ListRowKey.thread(open)) }
      }
      .onChange(of: model.topRequests) { _, _ in
        if let first = groups.first?.rows.first?.key {
          withAnimation { proxy.scrollTo(first, anchor: .top) }
        }
      }
    }
    .scrollDismissesKeyboard(.interactively)
    .onChange(of: topUpKey(state)) { _, _ in model.topUpBundles(endsShown: endsShown) }
    .onAppear {
      send(.closeThread)
      // its own screen shows every loaded thread, with Gmail's next page at the end.
      if bundle != nil { send(.showAll) }
    }
  }

  // the list's selection, as the list's checkmarks show and change it; picks keep their order.
  private var selection: Binding<Set<String>> {
    Binding {
      Set(list.state.selection)
    } set: { picked in
      var ordered = list.state.selection.filter(picked.contains)
      for key in list.state.selectableKeys where picked.contains(key) && !ordered.contains(key) {
        ordered.append(key)
      }
      list.select(ordered)
    }
  }

  @ViewBuilder
  private var foot: some View {
    Section {
      if todosHidden > 0 {
        Button(action: onMoreTodos) {
          Text(Self.moreTodosText(todosHidden)).font(.subheadline.weight(.semibold))
            .foregroundStyle(paper.accentStrong)
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.plain)
        // the next page shows when this end comes into view, as on Android.
        .onAppear(perform: onMoreTodos)
      }
      if view.isSearch && model.searchingEncrypted {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small).tint(paper.lock)
          Text("Searching encrypted mail…").font(.footnote).foregroundStyle(paper.textSecondary)
        }
        .frame(maxWidth: .infinity)
      }
      if let token = model.nextPages[view], model.listErrors[view] == nil {
        ProgressView()
          .frame(maxWidth: .infinity)
          // asked again once a load running now ends, so a page asked for meanwhile still comes.
          .task(id: "\(token)|\(model.loadingLists.contains(view))") {
            if !model.loadingLists.contains(view) { await model.loadMore(view) }
          }
      }
      if let error = model.listErrors[view] {
        ListError(text: error) { Task { await model.retryList(view) } }
          .frame(maxWidth: .infinity)
      }
      if focusHidden > 0 {
        FocusFooter(hidden: focusHidden) { model.setFocus(false) }
      }
    }
    .listRowBackground(Color.clear)
    .listRowSeparator(.hidden)
    .selectionDisabled()
  }

  // what changes which bundles need their next page.
  private func topUpKey(_ state: ListState<ListItem, ListItem>) -> String {
    let bundles = state.rows.compactMap { row -> String? in
      if case .bundle(let header) = row { "\(header.labelId):\(header.threads.count)" } else { nil }
    }
    return
      "\(bundles)|\(state.bundle?.labelId ?? "")|\(state.openBundleTail?.after ?? -1)|\(endsShown)"
  }

  private func send(_ event: ListEvent<ListItem, ListItem>) {
    switch list.send(event, supply: supply) {
    case .loadMore(let labelId): model.loadMoreBundle(labelId)
    case .edit(let todoId): model.startEditingTodo(todoId)
    // only an action key asks for this, and the iPhone sends none.
    case .act, nil: break
    }
  }

  /// a section's rows under its heading.
  private struct RowGroup: Identifiable {
    var id: String
    var header: ListSectionRow?
    var rows: [ListRow<ListItem, ListItem>]
  }

  // the whole list's rows by section, a bundle as its one row; or, for a bundle's own screen,
  // the threads and todos it shows and its "more" row.
  private static func groups(_ state: ListState<ListItem, ListItem>, bundle: String?)
    -> [RowGroup]
  {
    if let bundle {
      let rows = state.rows.filter { row in
        switch row {
        case .thread(let item): item.bundle == bundle
        case .todo(let item): item.bundle == bundle
        case .more(let more): more.labelId == bundle
        case .section, .bundle: false
        }
      }
      return rows.isEmpty ? [] : [RowGroup(id: "bundle:\(bundle)", header: nil, rows: rows)]
    }
    var groups: [RowGroup] = []
    for row in state.rows {
      switch row {
      case .section(let section):
        groups.append(RowGroup(id: section.key, header: section, rows: []))
      case .thread(let item) where item.bundle != nil: continue
      case .todo(let item) where item.bundle != nil: continue
      case .more: continue
      default:
        if groups.isEmpty { groups.append(RowGroup(id: "top", header: nil, rows: [])) }
        groups[groups.count - 1].rows.append(row)
      }
    }
    return groups
  }

  // whether the keys moved focus to the row `key`, which then shows it, as Android's rows do.
  private func keyed(_ key: String, _ state: ListState<ListItem, ListItem>) -> Bool {
    state.focus == key && state.focusBy == .keyboard
  }

  @ViewBuilder
  private func rowView(_ row: ListRow<ListItem, ListItem>, state: ListState<ListItem, ListItem>)
    -> some View
  {
    let separatorInset =
      Self.textInset + (row.isSelectable ? 0 : editIndent)
      + (Self.swipes(row) && !editing ? SwipeRow.rowInsets.leading : 0)
    Group {
      switch row {
      case .thread(let item), .todo(let item):
        itemView(item.data, key: item.key)
          .keyFocus(keyed(item.key, state))
          .tag(item.key)
      case .bundle(let header):
        bundleView(header)
          .keyFocus(keyed(header.key, state))
          .listRowBackground(paper.card)
          .selectionDisabled()
      case .more(let more):
        BundleMore(
          row: more, error: model.bundleErrors[more.labelId],
          onShowAll: { send(.showAll) }, onLoad: { model.loadMoreBundle(more.labelId) }
        )
        .padding(.leading, editIndent)
        .listRowBackground(paper.card)
        .selectionDisabled()
      case .section:
        EmptyView()
      }
    }
    // separators start where the rows' text does, past the avatar or mark, as Mail's.
    .alignmentGuide(.listRowSeparatorLeading) { _ in separatorInset }
  }

  // whether `row` swipes, and so fills the list's row edge to edge itself outside edit mode.
  private static func swipes(_ row: ListRow<ListItem, ListItem>) -> Bool {
    switch row {
    case .thread, .todo, .bundle: true
    case .more, .section: false
    }
  }

  /// how far a row's text starts past its leading edge: the avatar or mark and the gap after it.
  nonisolated static let textInset: CGFloat = 50

  // the Todos view's headings say how many rows they hold, as Android's.
  private func sectionTitle(_ section: ListSectionRow, state: ListState<ListItem, ListItem>)
    -> String
  {
    if section.section.hasPrefix("todos:") {
      let count = state.rows.filter { row in
        switch row {
        case .thread(let item): item.section == section.section
        case .todo(let item): item.section == section.section
        default: false
        }
      }.count
      return "\(section.title) · \(count)"
    } else {
      return section.title
    }
  }

  private func doneSection(_ key: String) { model.doneSection(key, in: view) }

  private func isSelected(_ key: String) -> Bool { list.state.selection.contains(key) }

  private func rowFill(_ key: String) -> Color { isSelected(key) ? paper.accentSoft : paper.card }

  // tinted while edited, as Android's.
  private func todoFill(_ todo: Todo, key: String) -> Color {
    isSelected(key) || model.highlightTodoId == todo.id
      ? paper.accentSoft : model.editingTodoId == todo.id ? paper.hover : paper.card
  }

  private func pick(_ key: String) { send(.pick(key: key, range: false)) }

  @ViewBuilder
  private func itemView(_ item: ListItem, key: String) -> some View {
    switch item {
    case .thread(let thread, let status, let todo):
      threadRow(thread, status: status, todo: todo, key: key)
        .allowsHitTesting(!editing)
        .swipeRow(
          threadSwipes(thread, status), id: key, fill: rowFill(key), enabled: !editing
        )
        .listRowBackground(rowFill(key))
        .contextMenu {
          // mail's row of large buttons heads the menu.
          if thread.gmailMessages.contains(where: { !$0.draft }) {
            ControlGroup {
              Button("Reply", systemImage: "arrowshape.turn.up.left") {
                model.answerRow(.reply, thread.id)
              }
              Button("Reply all", systemImage: "arrowshape.turn.up.left.2") {
                model.answerRow(.replyAll, thread.id)
              }
              Button("Forward", systemImage: "arrowshape.turn.up.right") {
                model.answerRow(.forward, thread.id)
              }
            }
          }
          ActionMenuItems(groups: threadMenu(thread).groups)
        } preview: {
          ThreadPreview(thread: thread, email: model.email, now: model.now)
            .environment(\.paper, paper)
        }
    case .todo(let todo, let status):
      todoRow(todo, status: status, key: key)
        .allowsHitTesting(!editing)
        .swipeRow(
          todoSwipes(todo, status), id: key, fill: todoFill(todo, key: key),
          enabled: !editing && model.editingTodoId != todo.id
        )
        // no swipe deletes, so VoiceOver gets Delete here as well as on the hold menu.
        .accessibilityActions {
          if !editing && model.editingTodoId != todo.id {
            Button("Delete", role: .destructive) { model.deleteTodo(todo.id) }
          }
        }
        .listRowBackground(todoFill(todo, key: key))
        // a todo being edited offers its text's own menu instead, as Android's opens none.
        .contextMenu {
          if model.editingTodoId != todo.id {
            ActionMenuItems(groups: todoMenu(todo, status))
          }
        }
    case .bundle:
      EmptyView()
    }
  }

  private func bundleView(_ header: ListBundleRow<ListItem, ListItem>) -> some View {
    let label = model.label(header.labelId)
    let name = label?.name ?? header.labelId
    let swipes = bundleSwipes(header, name: name)
    return Button {
      if list.state.bundle?.labelId != header.labelId { send(.tap(key: header.key)) }
    } label: {
      BundleRow(label: label, name: name, header: header, email: model.email, now: model.now)
        .padding(.leading, editIndent)
    }
    .buttonStyle(.plain)
    .allowsHitTesting(!editing)
    .swipeRow(swipes, id: header.key, fill: paper.card, enabled: !editing)
    .contextMenu {
      ActionMenuItems(groups: [
        swipes.leading.prefix(1).map(\.action) + swipes.trailing.prefix(1).map(\.action),
        Array(swipes.leading.dropFirst().map(\.action)),
        Array(swipes.trailing.dropFirst().map(\.action)),
        [
          ItemAction(id: "select", label: "Select", symbol: "checkmark.circle") {
            selectBundle(header)
          }
        ],
      ])
    }
  }

  // selects a bundle whole: its own screen opens with every thread and todo in it selected, as
  // the list's selection holds only rows it shows.
  private func selectBundle(_ header: ListBundleRow<ListItem, ListItem>) {
    if list.state.bundle?.labelId != header.labelId { send(.tap(key: header.key)) }
    send(.showAll)
    let keys = list.state.rows.compactMap { row -> String? in
      switch row {
      case .thread(let item) where item.bundle == header.labelId: item.key
      case .todo(let item) where item.bundle == header.labelId: item.key
      default: nil
      }
    }
    list.select(keys)
  }

  private func swipeStatus(_ id: String, _ status: RowSnooze) -> SwipeSnoozeStatus {
    switch status {
    case .snoozed: .snoozed
    case .lapsed: .lapsed
    case .none: model.woken.contains(id) ? .woken : .none
    }
  }

  private func threadMenu(_ thread: ThreadSummary) -> ThreadMenu {
    ThreadMenu(
      model: model, threadId: thread.id, actions: actions,
      sender: thread.senders.last.flatMap { $0.email.isEmpty ? nil : $0.email },
      onFilter: actions.filter)
  }

  // rightward: Snooze (a full swipe's), Pin and Important; leftward: Done (a full swipe's),
  // Delete and Label. Each acts on this row alone.
  private func threadSwipes(_ thread: ThreadSummary, _ status: RowSnooze) -> RowSwipes {
    let menu = threadMenu(thread)
    let offered = menu.offered
    func choice(_ action: ThreadAction, _ tint: Color, caption: String? = nil) -> SwipeChoice? {
      if offered.contains(action), let item = menu.item(action) {
        return SwipeChoice(action: item, tint: tint, caption: caption)
      } else {
        return nil
      }
    }
    let row = ThreadSwipeRow(
      status: swipeStatus(thread.id, status), inInbox: thread.inInbox,
      spamOrTrash: thread.isSpamOrTrash, inSnoozedView: view == .snoozed)
    let start = Swipe.threadSwipeAction(.start, row: row).map { threadSwipe($0, thread) }
    let end = Swipe.threadSwipeAction(.end, row: row).map { threadSwipe($0, thread) }
    let leading = [
      start, choice(.pin, fills.accent) ?? choice(.unpin, fills.accent),
      choice(.important, importantTint, caption: "Mark")
        ?? choice(.unimportant, importantTint, caption: "Unmark"),
    ]
    let removal = choice(.delete, fills.danger) ?? choice(.untrash, fills.accent, caption: "Inbox")
    let trailing = [
      end, removal?.action.label == end?.action.label ? nil : removal,
      choice(.label, labelTint),
    ]
    return RowSwipes(
      leading: leading.compactMap { $0 }, fullLeading: start != nil,
      trailing: trailing.compactMap { $0 }, fullTrailing: end != nil)
  }

  // swipe buttons keep light mode's fills, as Mail's keep their colors in dark mode.
  private var fills: Paper { paper.swipeFills }

  private var importantTint: Color { fills.tone("purple") }

  private var labelTint: Color { fills.tone("blue") }

  private func threadSwipe(_ action: ThreadSwipeAction, _ thread: ThreadSummary) -> SwipeChoice {
    let id = thread.id
    switch action {
    case .snooze:
      return SwipeChoice(
        action: ItemAction(id: "snooze", label: "Snooze", symbol: "clock") {
          actions.snooze(.thread(id, title: thread.shownSubject))
        }, tint: fills.snooze)
    case .wake:
      return SwipeChoice(
        action: ItemAction(id: "wake", label: "Wake now", symbol: "alarm") { model.wake(id) },
        tint: fills.accent, caption: "Wake")
    case .done:
      return SwipeChoice(
        action: ItemAction(id: "done", label: "Done", symbol: "checkmark") { model.done(id) },
        tint: fills.done)
    case .inbox:
      return SwipeChoice(
        action: ItemAction(id: "inbox", label: "Move to inbox", symbol: "tray.and.arrow.down") {
          model.moveToInbox(id)
        }, tint: fills.accent, caption: "Inbox")
    }
  }

  // rightward: Snooze or Restore (a full swipe's), then Pin; leftward: Done, or Restore on a done
  // todo. No swipe deletes; Delete is on the hold menu and VoiceOver's actions.
  private func todoSwipes(_ todo: Todo, _ status: RowSnooze) -> RowSwipes {
    let row = TodoSwipeRow(done: todo.done, snoozed: status.isSnoozed)
    let start = todoSwipe(Swipe.todoSwipeAction(.start, row: row), todo)
    let end = todoSwipe(Swipe.todoSwipeAction(.end, row: row), todo)
    return RowSwipes(
      leading: [start, SwipeChoice(action: todoPin(todo), tint: fills.accent)],
      fullLeading: true, trailing: [end], fullTrailing: true)
  }

  private func todoSwipe(_ action: TodoSwipeAction, _ todo: Todo) -> SwipeChoice {
    let id = todo.id
    switch action {
    case .snooze:
      return SwipeChoice(
        action: ItemAction(id: "snooze", label: "Snooze", symbol: "clock") {
          actions.snooze(.todo(id, title: Self.todoTitle(todo.text)))
        }, tint: fills.snooze)
    case .reactivate:
      return SwipeChoice(
        action: ItemAction(id: "restore", label: "Restore", symbol: "arrow.uturn.backward") {
          if todo.done { model.setTodoDone(id, false) } else { model.wakeTodo(id) }
        }, tint: fills.accent)
    case .done:
      return SwipeChoice(
        action: ItemAction(id: "done", label: "Done", symbol: "checkmark") {
          model.setTodoDone(id, true)
        }, tint: fills.done)
    }
  }

  private func todoPin(_ todo: Todo) -> ItemAction {
    let id = todo.id
    return todo.pinned
      ? ItemAction(id: "pin", label: "Unpin", symbol: "pin.slash") { model.toggleTodoPin(id) }
      : ItemAction(id: "pin", label: "Pin", symbol: "pin") { model.toggleTodoPin(id) }
  }

  private func todoDelete(_ todo: Todo) -> ItemAction {
    let id = todo.id
    return ItemAction(id: "delete", label: "Delete", symbol: "trash", destructive: true) {
      model.deleteTodo(id)
    }
  }

  // a todo's context menu: its swipes' moves, then Pin and Edit, its links' Open, Copy and
  // Share, and Delete last.
  private func todoMenu(_ todo: Todo, _ status: RowSnooze) -> [[ItemAction]] {
    let row = TodoSwipeRow(done: todo.done, snoozed: status.isSnoozed)
    var shown: [TodoSwipeAction] = []
    for side in [SwipeSide.start, .end] {
      let action = Swipe.todoSwipeAction(side, row: row)
      if !shown.contains(action) { shown.append(action) }
    }
    let moves = shown.map { todoSwipe($0, todo) }
    let id = todo.id
    let edit = ItemAction(id: "edit", label: "Edit", symbol: "pencil") {
      model.startEditingTodo(id)
    }
    return [
      moves.map(\.action), [todoPin(todo)] + (todo.done ? [] : [edit]),
      Self.linkItems(todo.text), [todoDelete(todo)],
    ].filter { !$0.isEmpty }
  }

  /// open link, Copy link and Share for each web link in `text`, each named by its address when
  /// there are several, as Android's `linkAccessibilityActions`.
  static func linkItems(_ text: String) -> [ItemAction] {
    var hrefs: [String] = []
    for link in WebLinks.findWebLinks(text) where !hrefs.contains(link.href) {
      hrefs.append(link.href)
    }
    let labels = ["open": "Open link", "copy": "Copy link", "share": "Share link"]
    return hrefs.flatMap { href -> [ItemAction] in
      guard let url = URL(string: href) else { return [] }
      let name = hrefs.count > 1 ? " \(LinkActions.shownAddress(href))" : ""
      return LinkActions.items(url).map { item in
        var named = item
        named.id = "\(item.id) \(href)"
        named.label = (labels[item.id] ?? item.label) + name
        return named
      }
    }
  }

  // rightward: Snooze all (a full swipe's), then Pin all; leftward: Done all (a full swipe's),
  // then Delete all.
  private func bundleSwipes(_ header: ListBundleRow<ListItem, ListItem>, name: String)
    -> RowSwipes
  {
    let threads = header.threads.compactMap { thread -> ThreadSummary? in
      if case .thread(let summary, _, _) = thread.data { summary } else { nil }
    }
    let todos = header.todos.compactMap { todo -> Todo? in
      if case .todo(let todo, _) = todo.data { todo } else { nil }
    }
    let count = Bundles.bundleCounts(
      threads: threads.count, unread: 0, more: header.more, todos: todos.count
    ).threads
    let labelId = header.labelId
    let ids = threads.map(\.id)
    let todoIds = todos.map(\.id)
    let unpins = Bundles.bundleUnpinsAll(
      shown: threads.map { SweptThread(id: $0.id, pinned: $0.isPinned) },
      todosPinned: todos.map(\.pinned), more: header.more)
    let pin =
      unpins
      ? ItemAction(id: "pin", label: "Unpin all", symbol: "pin.slash") {
        model.unpinBundle(threads: ids, todos: todos.filter(\.pinned).map(\.id))
      }
      : ItemAction(id: "pin", label: "Pin all", symbol: "pin") {
        model.pinBundle(labelId, threads: ids, todos: todos.filter { !$0.pinned }.map(\.id))
      }
    let delete = ItemAction(id: "delete", label: "Delete all", symbol: "trash", destructive: true) {
      model.deleteBundle(labelId, threads: ids, todos: todoIds)
    }
    func swipe(_ side: SwipeSide) -> SwipeChoice {
      let action = Swipe.bundleSwipeAction(side)
      let label = Swipe.bundleSwipeLabel(action, threads: count)
      switch action {
      case .snooze:
        return SwipeChoice(
          action: ItemAction(id: "snooze", label: label, symbol: "clock") {
            actions.snooze(
              .bundle(labelId, threads: ids, todos: todoIds, title: "Snooze all in \(name)"))
          }, tint: fills.snooze, caption: "Snooze")
      case .done:
        return SwipeChoice(
          action: ItemAction(id: "done", label: label, symbol: "checkmark") {
            model.doneBundle(labelId, threads: ids, todos: todoIds)
          }, tint: fills.done, caption: "Done")
      }
    }
    let start = swipe(.start)
    let end = swipe(.end)
    return RowSwipes(
      leading: [
        start, SwipeChoice(action: pin, tint: fills.accent, caption: unpins ? "Unpin" : "Pin"),
      ],
      fullLeading: true,
      trailing: [end, SwipeChoice(action: delete, tint: fills.danger, caption: "Delete")],
      fullTrailing: true)
  }

  private func threadRow(
    _ thread: ThreadSummary, status: RowSnooze, todo: EmailTodo?, key: String
  ) -> some View {
    Button {
      let before = list.state.open
      send(.tap(key: key))
      let after = list.state.open
      // in Drafts a row opens its draft in the composer, else its thread.
      if let draft = ThreadDrafts.draftsOpening(
        inDrafts: view == .drafts, eventType: "tap", openBefore: before, openAfter: after)
      {
        send(.closeThread)
        actions.openDraft(draft)
      } else if after == thread.id {
        actions.open(thread.id)
      }
    } label: {
      // the Todos view lists an email by its todo, once the todo has text.
      if view == .todos, let todo,
        !todo.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        EmailTodoRow(todo: todo) { pick(key) }
      } else {
        ThreadListRow(
          thread: thread, status: status, todo: todo, draftMark: model.draftMark(thread),
          stillSnoozed: view == .snoozed && model.skippedInbox.contains(thread.id),
          email: model.email, now: model.now
        ) {
          pick(key)
        }
      }
    }
    .buttonStyle(.plain)
    .modifier(ZoomSource(zoom: zoom, threadId: thread.id))
  }

  private func todoRow(_ todo: Todo, status: RowSnooze, key: String) -> some View {
    TodoRow(
      model: model, todo: todo, status: status, selecting: editing,
      probe: probes.probe(todo.id)
    ) {
      model.finishTodoEdit(todo.id)
      pick(key)
    }
  }

  /// a todo's name on a sheet: its text without style markers, else "Todo".
  static func todoTitle(_ text: String) -> String {
    let plain = StyledText.styledPlain(text).trimmingCharacters(in: .whitespacesAndNewlines)
    return plain.isEmpty ? "Todo" : plain
  }

  // the caption of the control that shows the next page of todos.
  private static func moreTodosText(_ hidden: Int) -> String {
    let next = min(hidden, TodoPages.pageSize)
    return next == 1 ? "Show 1 more todo" : "Show \(next) more todos"
  }
}

/// a thread row as the source its thread zooms from, where rows zoom.
private struct ZoomSource: ViewModifier {
  var zoom: ThreadZoom?
  var threadId: String

  func body(content: Content) -> some View {
    if let zoom {
      content.matchedTransitionSource(id: zoom.sourceId(threadId), in: zoom.namespace)
    } else {
      content
    }
  }
}

/// the row under an open bundle's threads, as Android's `BundleMore`: "Show N more" of those
/// loaded, or Gmail's next page (Loading…, or why it failed and Retry).
struct BundleMore: View {
  /// the row.
  var row: ListMoreRow
  /// why the bundle's last next page didn't load.
  var error: String?
  /// shows every loaded thread.
  var onShowAll: () -> Void
  /// fetches the next page.
  var onLoad: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    Button {
      if row.hidden > 0 { onShowAll() } else { onLoad() }
    } label: {
      HStack(spacing: 6) {
        if row.hidden > 0 {
          Text("Show \(row.hidden) more").foregroundStyle(paper.accentStrong)
        } else if let error, !row.loading {
          Text(error).foregroundStyle(paper.textSecondary)
          Text("Retry").foregroundStyle(paper.accentStrong)
        } else {
          Text(row.loading ? "Loading…" : "Show more")
            .foregroundStyle(row.loading ? paper.faint : paper.accentStrong)
        }
      }
      .font(.subheadline.weight(.medium))
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(row.hidden == 0 && row.loading)
  }
}

/// a section's heading, as Android's `SectionTitle`, with Done all on the right where it applies.
struct SectionHeader: View {
  /// heading text.
  var title: String
  /// marks the section done; nil hides the button.
  var doneAll: (() -> Void)? = nil
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title)
        .font(.headline)
        .foregroundStyle(paper.text)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      if let doneAll {
        Button("Done all", action: doneAll)
          .font(.subheadline)
          .foregroundStyle(paper.accentStrong)
          .buttonStyle(.borderless)
      }
    }
    .textCase(nil)
  }
}

/// a new message of this device's not in Gmail yet, as Android's local draft row: its recipients,
/// then its subject and first words; a tap opens it in the composer.
struct LocalDraftRow: View {
  /// the draft.
  var draft: LocalDraft
  /// opens it.
  var onOpen: () -> Void
  @Environment(\.paper) private var paper

  // its recipients, then its subject and first words.
  private var lines: (String, String) {
    func names(_ people: [Person]) -> String {
      people.map { $0.name.isEmpty ? $0.email : $0.name }.joined(separator: ", ")
    }
    let to = names(draft.to)
    let bcc = names(draft.bcc)
    let recipients =
      !to.isEmpty ? "To \(to)" : !bcc.isEmpty ? "To \(bcc) (Bcc)" : "(no recipients)"
    let subject = draft.subject.isEmpty ? "(no subject)" : draft.subject
    return (recipients, draft.snippet.isEmpty ? subject : "\(subject) — \(draft.snippet)")
  }

  var body: some View {
    let (recipients, rest) = lines
    Button(action: onOpen) {
      HStack(spacing: 14) {
        Image(systemName: "pencil")
          .font(.system(size: 16))
          .foregroundStyle(paper.accent)
          .frame(width: 36, height: 36)
          .background(paper.accentSoft, in: Circle())
        VStack(alignment: .leading, spacing: 3) {
          Text(recipients).font(AppFont.sender.weight(.semibold)).foregroundStyle(paper.text)
          Text(rest).font(.footnote).foregroundStyle(paper.textSecondary)
        }
        .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.vertical, 6)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint("Edit draft")
  }
}

extension View {
  /// the keyboard's focus shown over a row, as Android's focused rows tint.
  func keyFocus(_ focused: Bool) -> some View {
    modifier(KeyFocus(focused: focused))
  }
}

private struct KeyFocus: ViewModifier {
  let focused: Bool
  @Environment(\.paper) private var paper

  func body(content: Content) -> some View {
    content.overlay {
      if focused { paper.focus.opacity(0.24).allowsHitTesting(false) }
    }
  }
}
