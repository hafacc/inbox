import InboxCore
import SwiftUI

/// a thread's screen zooming from its row, given the zoom it opened with; pushed plainly without.
private struct ZoomedOpen: ViewModifier {
  var zoom: ThreadZoom?
  var threadId: String

  func body(content: Content) -> some View {
    if let zoom {
      content.navigationTransition(.zoom(sourceID: zoom.sourceId(threadId), in: zoom.namespace))
    } else {
      content
    }
  }
}

/// a screen pushed in a tab.
enum Route: Hashable {
  /// a thread, by id.
  case thread(String)
  /// a view without a tab of its own, opened from More.
  case list(MailView)
  /// settings.
  case settings
  /// settings › Encryption.
  case encryption
  /// settings › Address; `pointAtRetry` when the inbox notice's Fix it opened it.
  case address(pointAtRetry: Bool)
  /// settings › Signature.
  case signature
  /// settings › Labels.
  case labels
  /// settings › Filters.
  case filters
  /// the inbox's open bundle, on its own screen, by its label id.
  case bundle(String)

  /// whether it is a bundle's screen.
  var isBundle: Bool {
    if case .bundle = self { true } else { false }
  }
}

/// a tab of the tab bar.
enum AppTab: Hashable {
  /// a view with a tab of its own (`MailView.tabViews`).
  case list(MailView)
  /// more: the other views, the labels, Focus, Settings and the account.
  case more
  /// search.
  case search
}

/// what the search tab opens with; a new one starts search over.
struct SearchStart: Equatable {
  /// tells one start from the next.
  var id = 0
  /// the query searched at once, empty for none.
  var query = ""
  /// text typed but not searched yet, its completions open, empty for none.
  var typing = ""
}

/// the signed-in app, in iOS's tab bar.
///
/// Inbox, Snoozed, and Todos while they show or else Done each have a tab (`MailView.tabViews`),
/// More lists the rest (`MoreScreen`), and search is its own round button. A list shows under the
/// view's large title with Focus (in the inbox), New todo, Compose and More (Select, label
/// settings) at the top; in edit mode the tab bar gives way to the selection's actions. A tab's
/// screens push in its own stack; only the tab shown has one, as the lists share one model. Also
/// the open bundle's own screen, the undo bar, and the sheets they open.
struct MailScreen: View {
  @Bindable var app: AppModel
  @Bindable var model: MailModel
  @State private var tab = AppTab.list(.inbox)
  // the stack of the tab shown; a tab starts at its root, except that More opens again on the view
  // it showed (`moreView`).
  @State private var path: [Route] = []
  @State private var moreView: MailView?
  // the tab Escape goes back to from search.
  @State private var tabBeforeSearch = AppTab.list(.inbox)
  @State private var searchStart = SearchStart()
  @State private var dismissedNotice: String?
  @State private var snoozing: SnoozeTarget?
  @State private var snoozeStep = TimeSheetStep.menu
  @State private var snoozeClockOpen = false
  @State private var labeling: LabelTarget?
  // whether the label sheet open for the selection changed anything.
  @State private var selectionLabeled = false
  @State private var demoPage: InfoPage?
  @State private var labelSettings: LabelSettingsTarget?
  @State private var filtering: FilterStart?
  // whether Select put the list in edit mode, which then stays with nothing selected.
  @State private var selectMode = false
  @State private var demoFilter = false
  // the saved copy of the thread a sideways swipe last opened, shown until it opens.
  @State private var pagedPreview: MailThread?
  @Namespace private var zoomSpace
  // the thread last opened from its row (or swiped to from one), which zooms from that row; a
  // thread opened another way has no row to zoom from.
  @State private var zoomedThread: String?
  @Environment(\.paper) private var paper

  // cloudflare's mail confirming the @hafa.cc address, as Android's.
  private static let confirmationSearch = "from:cloudflare.com in:anywhere newer_than:2d"

  private var actions: ListActions {
    ListActions(
      open: { threadId in
        zoomedThread = threadId
        path.append(.thread(threadId))
      },
      openDraft: { threadId in
        Task {
          await model.sending.openThreadDraft(Set(model.threadsOf(threadId))) {
            path.append(.thread(threadId))
          }
        }
      },
      snooze: { snoozing = $0 },
      label: { labeling = LabelTarget(threadIds: [$0]) },
      search: { openSearch($0) },
      filter: { filtering = FilterStart(editor: FilterEditorScreen.senderFilter($0)) },
      labelSettings: { labelSettings = LabelSettingsTarget(labelId: $0) })
  }

  var body: some View {
    tabs
      .tint(paper.accent)
      .environment(\.threadZoom, ThreadZoom(namespace: zoomSpace, search: false))
      .sheet(
        item: $snoozing,
        onDismiss: {
          snoozeStep = .menu
          snoozeClockOpen = false
        }
      ) { target in
        let todoId: String? = if case .todo(let id, _) = target { id } else { nil }
        SnoozeSheet(
          heading: "Snooze", title: target.title, rows: { model.snoozeChoices(now: $0) },
          quickTimes: { TimeChoices.quickTimes(stats: model.account.snoozeStats, now: $0) },
          repeatRule: todoId.flatMap { model.todo($0)?.repeat },
          onRepeat: todoId.map { id in { draft in model.setTodoRepeat(id, draft) } },
          openStep: snoozeStep, openClock: snoozeClockOpen
        ) { choice in
          if model.snooze(target, to: choice) {
            if case .thread(let id, _) = target, path.last == .thread(id) { path.removeLast() }
            if case .rows = target { model.selected = [] }
            return true
          } else {
            return false
          }
        }
      }
      .sheet(
        item: Binding(
          get: { model.sending.parked ? nil : model.sending.composer },
          // a swipe down parks it, as Minimize does.
          set: { request in if request == nil { model.sending.parkOpen() } })
      ) { request in
        ComposeScreen(
          model: model, request: request, onViewOutbox: showOutbox,
          onOpenEncryption: { path = [.settings, .encryption] })
      }
      .sheet(item: $labelSettings) { target in
        LabelSettingsSheet(model: model, labelId: target.labelId)
      }
      .sheet(item: $demoPage) { page in InfoSheet(page: page) }
      .sheet(
        item: $labeling,
        onDismiss: {
          // the selection stays while the sheet is open, for more labels, and ends on closing
          // once anything changed.
          if selectionLabeled { model.selected = [] }
          selectionLabeled = false
        }
      ) { target in
        LabelSheet(model: model, threadIds: target.threadIds, todoIds: target.todoIds) { action in
          guard target.selection else { return }
          if Selection.selectionAfter(action) == .clear {
            model.selected = []
          } else {
            selectionLabeled = true
          }
        }
      }
      .sheet(item: $filtering) { start in
        FilterEditorScreen(model: model, start: start.editor) { query in openSearch(query) }
      }
      .modifier(ActionHaptics(model: model))
      .environment(\.contactPhotos, model)
      .task { openDemoScreen() }
      .onChange(of: model.list.state.bundle?.labelId) { _, labelId in followBundle(labelId) }
      .task(id: model.notificationOpen) { await openFromNotification() }
      .onChange(of: model.sendDoneRoute) { _, route in followSendDone(route) }
      // encryption is hidden from this account, so its page gives way to Settings.
      .onChange(of: model.encryption.available, initial: true) { _, available in
        if available == false { path.removeAll { $0 == .encryption } }
      }
      .onChange(of: app.quickAction, initial: true) { _, action in
        guard let action else { return }
        app.quickAction = nil
        snoozing = nil
        // a message being written stays open for New email; for the rest it is kept as a draft,
        // as are the selection and an open thread closed, as Android's.
        if action != .newEmail {
          model.sending.closeComposer()
          model.selected = []
          path = []
        }
        switch action {
        case .newEmail: model.sending.composeNew()
        case .newTodo:
          model.newTodo()
          follow(model.view)
        case .search: openSearch("")
        }
      }
      // a mail link or a share opens a new message over whatever is open, as New email does.
      .onChange(of: app.inbound?.id, initial: true) {
        guard let request = app.takeInbound() else { return }
        snoozing = nil
        model.sending.composeFrom(request.prefill, files: request.files) {
          if let folder = request.folder { ShareInbox.remove(folder) }
        }
      }
      #if os(iOS)
        .onChange(of: model.account.settings.showTodos, initial: true) { _, todosOn in
          QuickActions.shared.offer(todosOn: todosOn)
        }
        .background {
          KeyCatcher(
            refocus: KeyRefocus(
              tab: tab, path: path, view: model.view, open: model.activeList.state.open))
        }
        .onAppear { HardwareKeys.shared.handler = { hardwareKey($0) } }
        .onDisappear { HardwareKeys.shared.handler = nil }
      #endif
      .onChange(of: model.highlightTodoId) { _, id in
        guard id != nil else { return }
        snoozing = nil
        path = []
        follow(model.view)
      }
      // VoiceOver hears what the bars, the selection's count and the offline mark say as they
      // change, as TalkBack hears Android's live regions.
      .onChange(of: model.undo?.id) { _, id in
        if id != nil, let text = model.undo?.text { announce(text) }
      }
      .onChange(of: model.sending.notice) { _, notice in
        if let notice { announce(notice.label(now: Date().epochMs)) }
      }
      .onChange(of: model.selected.count) { _, count in
        if count > 0 { announce("\(count) selected") }
      }
      .onChange(of: model.offline ? model.waitingChanges : nil) { _, waiting in
        if let waiting { announce(OfflineMark.said(waiting: waiting)) }
      }
  }

  // how many sends failed.
  private var failedSends: Int {
    model.account.outbox.count { $0.status == .failed }
  }

  // the tab bar, keeping the tab, its stack and the shown view in step.
  private var tabs: some View {
    TabView(selection: Binding(get: { tab }, set: pickTab)) {
      listTab(.inbox)
      listTab(.snoozed)
      listTab(model.account.settings.showTodos ? .todos : .done)
      Tab("More", systemImage: "ellipsis", value: AppTab.more) {
        tabStack(.more)
      }
      // how many sends failed, as the Outbox in it shows, else a mark while the @hafa.cc address
      // isn't set up, as Settings in it carries.
      .badge(
        failedSends > 0
          ? Text("\(failedSends)") : model.addressNotice != nil ? Text("!") : nil)
      Tab(value: AppTab.search, role: .search) {
        tabStack(.search)
      }
    }
    // search as its own round button beside the bar, whose field opens at the bottom.
    .tabViewSearchActivation(.searchTabSelection)
    .onChange(of: tab, initial: true) { before, now in
      model.setSearchOpen(now == .search)
      if now == .search && before != .search { tabBeforeSearch = before }
    }
    .onChange(of: path) { before, now in
      selectMode = false
      if before.contains(where: \.isBundle) && !now.contains(where: \.isBundle) {
        model.list.send(.closeBundle)
      }
      if tab == .more {
        if case .list(let view) = now.first {
          moreView = view
          if model.view != view { model.show(view) }
        } else {
          moreView = nil
        }
      }
    }
    .onChange(of: model.view) { _, view in follow(view) }
    // done and Todos trade places between a tab and More as todos show or not.
    .onChange(of: model.account.settings.showTodos) {
      if case .list(let view) = tab, !tabViews.contains(view) { follow(view) }
    }
  }

  private func listTab(_ view: MailView) -> some TabContent<AppTab> {
    Tab(value: AppTab.list(view)) {
      tabStack(.list(view))
    } label: {
      Label(model.title(of: view), systemImage: view.symbol)
        // outlined, as the app's other symbols.
        .environment(\.symbolVariants, .none)
    }
  }

  private var tabViews: [MailView] { MailView.tabViews(todos: model.account.settings.showTodos) }

  // a tab's stack while it is shown; the rest stay empty, as the lists share one model.
  @ViewBuilder
  private func tabStack(_ shown: AppTab) -> some View {
    if tab == shown {
      NavigationStack(path: $path) {
        tabRoot(shown)
          .navigationDestination(for: Route.self) { route in
            destination(route).parkedStrip(model.sending)
          }
      }
    } else {
      paper.page
    }
  }

  @ViewBuilder
  private func tabRoot(_ shown: AppTab) -> some View {
    switch shown {
    case .list: listScreen
    case .more:
      MoreScreen(app: app, model: model)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBars }
        .parkedStrip(model.sending)
    case .search: searchRoot
    }
  }

  // a tab picked: another one shows its view (More the view it showed last); the one shown goes
  // back to its root, or at its root scrolls to the top.
  private func pick(_ next: AppTab) {
    if next == tab {
      if !path.isEmpty {
        path = []
      } else if case .list = tab {
        model.topRequests += 1
      }
      return
    }
    path = []
    tab = next
    switch next {
    case .list(let view): if model.view != view { model.show(view) }
    case .more: if let moreView { path = [.list(moreView)] }
    case .search: break
    }
  }

  // a tab picked from the bar: picking a view also empties search, its query and any text typed
  // but not searched, as the web's does.
  private func pickTab(_ next: AppTab) {
    if next != .search { emptySearch() }
    pick(next)
  }

  // starts the search tab over, empty.
  private func emptySearch() {
    searchStart = SearchStart(id: searchStart.id + 1)
  }

  // shows the tab of a view shown from elsewhere (the send bar's View, a notification, a search for
  // `in:outbox`): its own, or More with the view pushed.
  private func follow(_ view: MailView) {
    // a view picked while searching (a g key, New todo) empties search, as a picked tab does.
    if tab == .search && !view.isSearch { emptySearch() }
    if tabViews.contains(view) {
      guard tab != .list(view) else { return }
      path = []
      tab = .list(view)
    } else if !view.isSearch, tab != .more || path.first != .list(view) {
      tab = .more
      path = [.list(view)]
    }
  }

  // opens the search tab on a new search for `query`, empty to type one.
  private func openSearch(_ query: String, typing: String = "") {
    searchStart = SearchStart(id: searchStart.id + 1, query: query, typing: typing)
    path = []
    tab = .search
  }

  // a hardware key (`ListKeys`) on the list, search's list or the open thread, as Android's
  // `ListKeys` on its mail page: not on the composer, the Outbox or Settings; with a menu or sheet
  // up, Escape closes it and the rest wait.
  private func hardwareKey(_ key: ListKeys.Key) {
    guard let event: ListEvent<ListItem, ListItem> = ListKeys.event(key) else { return }
    if model.sending.composer != nil && !model.sending.parked { return }
    let back = key == .escape
    if snoozing != nil || labeling != nil || labelSettings != nil || demoPage != nil
      || filtering != nil
    {
      if back {
        snoozing = nil
        labeling = nil
        labelSettings = nil
        demoPage = nil
        filtering = nil
      }
      return
    }
    switch path.last {
    case nil: if tab == .more { return }
    case .list(let view): if view == .outbox { return }
    case .thread, .bundle: break
    default: return
    }
    let list = model.activeList
    // escape with nothing open or selected leaves search, as the web's.
    if back, tab == .search, path.isEmpty, list.state.open == nil, model.selected.isEmpty {
      pick(tabBeforeSearch)
      return
    }
    // a thread opened from outside the list (a notification, the Outbox) is the list's open one.
    if case .thread(let id) = path.last, list.state.open != id {
      list.send(.openThread(id: id))
    }
    // a key that starts a selection turns edit mode on first and selects on the next turn: given
    // both in one update, the List drops the selection. The selection then holds edit mode.
    if !editing, !list.state.step(event).selection.isEmpty {
      selectMode = true
      DispatchQueue.main.async {
        hardwareKey(key)
        selectMode = false
      }
      return
    }
    let before = list.state.open
    let effect = list.send(event)
    let after = list.state.open
    if let draft = ThreadDrafts.draftsOpening(
      inDrafts: model.view == .drafts && !model.searchOpen,
      eventType: key == .enter || key == .text("o") ? "enter" : "key",
      openBefore: before, openAfter: after)
    {
      list.send(.closeThread)
      actions.openDraft(draft)
    } else if after != before {
      let onThread: Bool = if case .thread = path.last { true } else { false }
      if let after {
        zoomedThread = after
        if onThread { path[path.count - 1] = .thread(after) } else { path.append(.thread(after)) }
      } else if onThread {
        path.removeLast()
      }
    }
    switch effect {
    case .act(let action, let target):
      guard let command = ListKeys.Command(rawValue: action) else { return }
      keyCommand(command, target)
    case .edit(let todoId): model.startEditingTodo(todoId)
    case .loadMore(let labelId): model.loadMoreBundle(labelId)
    case nil: break
    }
  }

  // an action key on what the list says it acts on; on the open thread, Done, spam and unread
  // close it, as its own buttons do.
  private func keyCommand(_ command: ListKeys.Command, _ target: ListTarget) {
    let menu = model.applyKey(command, to: target)
    switch menu {
    case .snooze?:
      if let bundle = target.bundle {
        snoozing = .bundle(
          bundle, threads: target.threads, todos: target.todos,
          title: "Snooze all in \(model.label(bundle)?.name ?? bundle)")
      } else if target.from == .selection {
        snoozing = .rows(
          threads: target.threads, todos: target.todos,
          title: snoozeSelectionTitle(threads: target.threads.count, todos: target.todos.count))
      } else if let id = target.threads.first {
        snoozing = .thread(id, title: model.rowSummary(id)?.shownSubject ?? "")
      } else if let id = target.todos.first, let todo = model.todo(id) {
        snoozing = .todo(id, title: MailList.todoTitle(todo.text))
      }
    case .label?:
      let todoIds = target.from == .selection ? target.todos : []
      if !target.threads.isEmpty || !todoIds.isEmpty {
        labeling = LabelTarget(
          threadIds: target.threads, todoIds: todoIds, selection: target.from == .selection)
      }
    case nil:
      if target.from == .thread, [.done, .spam, .unread].contains(command),
        case .thread = path.last
      {
        model.activeList.send(.closeThread)
        path.removeLast()
      }
    }
  }

  private func announce(_ text: String) {
    AccessibilityNotification.Announcement(text).post()
  }

  // closes the open thread Send & done marked done, or opens it again as the send is undone.
  private func followSendDone(_ route: SendDoneRoute?) {
    guard let route else { return }
    model.sendDoneRoute = nil
    if route.open {
      guard !path.contains(where: { if case .thread = $0 { true } else { false } }) else { return }
      zoomedThread = nil
      path.append(.thread(route.threadId))
    } else if path.last == .thread(route.threadId) {
      model.activeList.send(.closeThread)
      path.removeLast()
    }
  }

  // opens the thread a notification asked for, with its answer in the composer for Reply; a
  // message already being written stays open. The request is cleared only once handled, as
  // clearing it restarts this task.
  private func openFromNotification() async {
    guard let request = model.notificationOpen else { return }
    snoozing = nil
    model.selected = []
    if path.last != .thread(request.threadId) { path = [.thread(request.threadId)] }
    if request.answer, model.sending.composer == nil,
      let draft = await model.notificationAnswer(
        threadId: request.threadId, messageId: request.messageId),
      !Task.isCancelled, model.sending.composer == nil
    {
      model.sending.open(ComposeRequest(draft: draft))
    }
    if model.notificationOpen == request { model.notificationOpen = nil }
  }

  private var shownKeys: [String] { model.activeList.state.selectableKeys }

  // the selection's actions as `Selection.selectionOffer` has them, placed as
  // `Selection.selectionBar` places them: its slots on the bottom bar, the rest under More.
  private var selectionMenu: ActionGroups {
    let threadIds = model.selectedThreadIds
    let todoIds = model.selectedTodoIds
    let threadSet = model.selectedThreads(threadIds)
    let todoPlan = Selection.todoSelectionPlan(threadSet, todos: model.selectedTodos(todoIds))
    let offer = Selection.selectionOffer(
      threadSet, todos: model.selectedTodos(todoIds), bundlePins: false)
    func item(_ action: SelectionBarAction) -> ItemAction {
      let run: @MainActor () -> Void = {
        switch action {
        case .snooze:
          snoozing = .rows(
            threads: model.selectedThreadIds, todos: todoPlan.snooze,
            title: snoozeSelectionTitle(threads: threadIds.count, todos: todoIds.count))
        case .label:
          labeling = LabelTarget(
            threadIds: model.selectedThreadIds, todoIds: model.selectedTodoIds, selection: true)
        default: model.applyToSelection(action)
        }
      }
      let key = action.rawValue
      return switch action {
      case .done: ItemAction(id: key, label: "Done", symbol: "checkmark", run: run)
      case .inbox:
        ItemAction(id: key, label: "Move to inbox", symbol: "tray.and.arrow.down", run: run)
      case .snooze: ItemAction(id: key, label: "Snooze", symbol: "clock", run: run)
      case .wake: ItemAction(id: key, label: "Wake now", symbol: "alarm", run: run)
      case .pin:
        offer.pinOn
          ? ItemAction(id: key, label: "Pin", symbol: "pin", run: run)
          : ItemAction(id: key, label: "Unpin", symbol: "pin.slash", run: run)
      case .label: ItemAction(id: key, label: "Label", symbol: "tag", run: run)
      case .read:
        offer.unreadOn
          ? ItemAction(id: key, label: "Mark unread", symbol: "envelope.badge", run: run)
          : ItemAction(id: key, label: "Mark read", symbol: "envelope.open", run: run)
      case .spam:
        offer.spamOn
          ? ItemAction(id: key, label: "Report spam", symbol: "exclamationmark.octagon", run: run)
          : ItemAction(id: key, label: "Not spam", symbol: "checkmark.shield", run: run)
      case .delete:
        offer.untrash
          ? ItemAction(id: key, label: "Move to inbox", symbol: "tray.and.arrow.down", run: run)
          : ItemAction(id: key, label: "Delete", symbol: "trash", destructive: true, run: run)
      }
    }
    let placed = Selection.selectionBar(offer.available)
    return ActionGroups(bar: placed.bar.map(item), more: placed.more.map(item))
  }

  // whether the list in use is in edit mode: Select was tapped, or rows are selected.
  private var editing: Bool { selectMode || !model.selected.isEmpty }

  private var editMode: Binding<EditMode> {
    .constant(editing ? .active : .inactive)
  }

  private var selectedTitle: String {
    let count = model.selected.count
    return count == 0 ? "Select items" : "\(count) selected"
  }

  private func endSelecting() {
    selectMode = false
    model.activeList.send(.clearSelection)
  }

  // shows the open bundle's own screen while the list has one open, and leaves it once it closes.
  private func followBundle(_ labelId: String?) {
    if let labelId {
      guard !path.contains(.bundle(labelId)) else { return }
      path.removeAll(where: \.isBundle)
      path.append(.bundle(labelId))
    } else if let index = path.firstIndex(where: \.isBundle) {
      path.removeSubrange(index...)
    }
  }

  private var listScreen: some View {
    content
      .environment(\.editMode, editMode)
      .safeAreaInset(edge: .top, spacing: 0) { notices }
      .safeAreaInset(edge: .bottom, spacing: 0) { bottomBars }
      .parkedStrip(model.sending)
      .background(paper.page)
      .navigationTitle(editing ? selectedTitle : model.title)
      .navigationSubtitle(model.offline ? OfflineMark.shown(waiting: model.waitingChanges) : "")
      .navigationBarTitleDisplayMode(.large)
      .toolbar { listToolbar }
      // the selection's actions take the bottom.
      .toolbar(editing ? .hidden : .automatic, for: .tabBar)
  }

  @ViewBuilder
  private var notices: some View {
    if model.view == .inbox {
      VStack(spacing: 0) {
        if model.addressWorking { AddressWorkingLine(address: model.account.hafaAddress ?? "") }
        if let notice = model.addressNotice, notice != dismissedNotice {
          AddressNoticeLine(text: notice) {
            // address alone, so Back returns to the inbox, as Android's.
            path = [.address(pointAtRetry: true)]
          } onDismiss: {
            dismissedNotice = notice
          }
        }
      }
    }
  }

  // the undo and send bars over the bottom of a list.
  private var bottomBars: some View {
    UndoBar(model: model, onOutbox: showOutbox)
      .padding(.horizontal, 16)
      .padding(.bottom, model.undo != nil || model.sending.notice != nil ? 8 : 0)
  }

  // the top bar: Focus (in the inbox) leading; New todo and Compose together, then More (Select,
  // label settings), trailing. The Outbox has nothing to select.
  @ToolbarContentBuilder
  private var listToolbar: some ToolbarContent {
    if editing {
      selectionTopBar
      selectionBottomBar
    } else {
      if model.view == .inbox {
        ToolbarItem(placement: .topBarLeading) { focusButton }
      }
      newItemsBar
      if model.view != .outbox {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
          moreMenu {
            selectButton
            if case .label(let labelId) = model.view, let open = actions.labelSettings {
              Button("Label settings", systemImage: "slider.horizontal.3") { open(labelId) }
            }
          }
        }
      }
    }
  }

  // more: what the screen offers besides its bars.
  private func moreMenu<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
    Menu {
      items()
    } label: {
      MoreLabel()
    }
    .tint(paper.text)
  }

  private var selectButton: some View {
    Button("Select", systemImage: "checkmark.circle") { selectMode = true }
  }

  // the inbox's focus switch: on, it fills in the accent.
  @ViewBuilder
  private var focusButton: some View {
    let button = Button("Focus", systemImage: "viewfinder") { model.setFocus(!model.focusOn) }
      .accessibilityLabel("Focus: show only pinned mail and todos")
      .accessibilityValue(model.focusOn ? "On" : "Off")
      .accessibilityAddTraits(.isToggle)
    if model.focusOn {
      button.buttonStyle(.glassProminent).tint(paper.accent)
    } else {
      button
    }
  }

  // new todo (while todos show) and Compose, sharing one background.
  @ToolbarContentBuilder
  private var newItemsBar: some ToolbarContent {
    ToolbarItemGroup(placement: .topBarTrailing) {
      if model.account.settings.showTodos {
        Button("New todo", systemImage: "checkmark.circle.badge.plus") { model.newTodo() }
      }
      Button("Compose", systemImage: "square.and.pencil") { model.sending.composeNew() }
    }
  }

  @ToolbarContentBuilder
  private var selectionTopBar: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) { selectAllButton() }
    ToolbarItem(placement: .topBarTrailing) {
      Button("Cancel", action: endSelecting)
    }
  }

  // select all, or none once all are.
  private func selectAllButton() -> some View {
    let all = Selection.allSelected(model.selected, shown: shownKeys)
    return Button(all ? "Select None" : "Select All") {
      selectMode = true
      model.activeList.send(.pickAll)
    }
  }

  // the selection's actions in Mail's glass groups along the bottom: Done and Snooze (or what
  // takes their places), Pin and Label, then More alone at the right.
  @ToolbarContentBuilder
  private var selectionBottomBar: some ToolbarContent {
    let menu = selectionMenu
    let moves = Set([SelectionBarAction.done, .inbox, .snooze, .wake].map(\.rawValue))
    ToolbarItemGroup(placement: .bottomBar) {
      ForEach(menu.bar.filter { moves.contains($0.id) }) { item in selectionButton(item) }
    }
    ToolbarSpacer(.flexible, placement: .bottomBar)
    ToolbarItemGroup(placement: .bottomBar) {
      ForEach(menu.bar.filter { !moves.contains($0.id) }) { item in selectionButton(item) }
    }
    ToolbarSpacer(.flexible, placement: .bottomBar)
    if !menu.more.isEmpty {
      ToolbarItem(placement: .bottomBar) {
        Menu {
          // titled with what it acts on, as Android's sheet.
          Section(selectedTitle) {
            ForEach(menu.more) { item in selectionButton(item) }
          }
        } label: {
          MoreLabel()
        }
        .tint(paper.text)
      }
    }
  }

  private func selectionButton(_ item: ItemAction) -> some View {
    Button(role: item.destructive ? .destructive : nil) {
      item.run()
      selectMode = false
    } label: {
      Label(item.label, systemImage: item.symbol)
    }
  }

  @ViewBuilder
  private var content: some View {
    if model.view == .outbox {
      OutboxList(model: model) { threadId in path.append(.thread(threadId)) }
    } else {
      let sections = model.sections
      let localOnly = model.view == .drafts ? model.localOnlyDrafts : []
      // a page whose threads all filter out leaves no rows: the list's foot fetches the next one,
      // as Android's.
      let more = model.nextPages[model.view] != nil && model.listError == nil
      if sections.isEmpty && localOnly.isEmpty && !more {
        // scrolls so pull to refresh works on an empty list too.
        ScrollView {
          EmptyList(model: model).containerRelativeFrame(.vertical)
        }
        // bundles whose loaded threads all left fetch their next page.
        .task(id: model.bundleIds) { model.topUpBundles(endsShown: []) }
        .refreshable { await model.reload() }
      } else {
        MailList(
          model: model, list: model.list, supply: model.supply(for: model.view),
          view: model.view, actions: actions, localOnly: localOnly,
          focusHidden: model.view == .inbox && model.focusOn ? model.focusedInbox.hidden : 0,
          todosHidden: model.view == .todos ? model.todosHidden : 0,
          onMoreTodos: { model.showMoreTodos() }
        )
        .refreshable { await model.reload() }
      }
    }
  }

  // the open bundle's own screen: its threads and todos as the list's rows, with Snooze all and
  // Done all along the bottom and its label's settings at the top.
  private func bundleScreen(_ labelId: String) -> some View {
    let name = model.label(labelId)?.name ?? labelId
    return MailList(
      model: model, list: model.list, supply: model.supply(for: model.view), view: model.view,
      actions: actions, bundle: labelId
    )
    .refreshable { await model.reload() }
    .environment(\.editMode, editMode)
    .safeAreaInset(edge: .bottom, spacing: 0) { bottomBars }
    .background(paper.page)
    .navigationTitle(editing ? selectedTitle : name)
    // its own bottom bar takes the tab bar's place.
    .toolbar(.hidden, for: .tabBar)
    .toolbar {
      if editing {
        selectionTopBar
        selectionBottomBar
      } else {
        ToolbarItem(placement: .topBarTrailing) {
          moreMenu {
            selectButton
            if let open = actions.labelSettings {
              Button("\(name) settings", systemImage: "slider.horizontal.3") { open(labelId) }
            }
          }
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
          Button("Snooze all", systemImage: "clock") { snoozeBundle(labelId, name: name) }
          Button("Done all", systemImage: "checkmark") { doneBundle(labelId) }
        }
      }
    }
  }

  private func bundleHeader(_ labelId: String) -> ListBundleRow<ListItem, ListItem>? {
    model.list.state.rows.lazy.compactMap { row -> ListBundleRow<ListItem, ListItem>? in
      if case .bundle(let header) = row, header.labelId == labelId { header } else { nil }
    }.first
  }

  private func snoozeBundle(_ labelId: String, name: String) {
    guard let header = bundleHeader(labelId) else { return }
    snoozing = .bundle(
      labelId, threads: header.threads.map(\.id), todos: header.todos.map(\.id),
      title: "Snooze all in \(name)")
  }

  // marks the bundle's unpinned threads and its todos done, as Android's bundle footer.
  private func doneBundle(_ labelId: String) {
    guard let header = bundleHeader(labelId) else { return }
    let unpinned = header.threads.compactMap { thread -> String? in
      if case .thread(let summary, _, _) = thread.data, !summary.isPinned {
        summary.id
      } else {
        nil
      }
    }
    model.doneBundle(labelId, threads: unpinned, todos: header.todos.map(\.id))
  }

  @ViewBuilder
  private func destination(_ route: Route) -> some View {
    switch route {
    case .thread(let id):
      ThreadScreen(
        model: model, threadId: id, actions: actions, opensFilter: demoFilter,
        neighbors: pageNeighbors(id),
        preview: pagedPreview?.id == id ? pagedPreview : nil, zoomed: zoomedThread == id,
        onPage: page
      )
      // a swipe swaps the route in place, which would keep the last thread's state.
      .id(id)
      .modifier(ZoomedOpen(zoom: zoomedThread == id ? zoom : nil, threadId: id))
      // above the thread's bottom bar.
      .overlay(alignment: .bottom) {
        UndoBar(model: model, onOutbox: showOutbox)
          .padding(.horizontal, 16)
          .padding(.bottom, 8)
      }
      // its own bottom bar takes the tab bar's place, as Mail's.
      .toolbar(.hidden, for: .tabBar)
    case .list: listScreen
    case .bundle(let labelId): bundleScreen(labelId)
    default:
      settingsDestination(route).overlay(alignment: .bottom) { pageBars.padding(.bottom, 20) }
    }
  }

  // the zoom an open thread came from: search's rows in the search tab, else the list's.
  private var zoom: ThreadZoom {
    ThreadZoom(namespace: zoomSpace, search: tab == .search)
  }

  // the threads either side of open thread `id` in the list shown, as a thread opened from
  // outside the list (a notification, the Outbox) would sit there once opened.
  private func pageNeighbors(_ id: String) -> OpenNeighbors {
    let state = model.activeList.state
    return (state.open == id ? state : state.step(.openThread(id: id))).openNeighbors
  }

  // a sideways swipe on the open thread landed on `neighbor`: a tap on its row, as Android's, which
  // opens it in place of the open one at once; in Drafts the tap opens its draft and the thread
  // closes. Says whether the neighbor opened.
  private func page(to neighbor: String, preview: MailThread?) -> Bool {
    guard case .thread(let from) = path.last else { return false }
    let list = model.activeList
    if list.state.open != from { list.send(.openThread(id: from)) }
    if case .loadMore(let labelId) = list.send(.tap(key: ListRowKey.thread(neighbor))) {
      model.loadMoreBundle(labelId)
    }
    let after = list.state.open
    if let draft = ThreadDrafts.draftsOpening(
      inDrafts: model.view == .drafts && !model.searchOpen, eventType: "tap", openBefore: from,
      openAfter: after)
    {
      list.send(.closeThread)
      path.removeLast()
      actions.openDraft(draft)
      return false
    }
    guard after == neighbor else { return false }
    pagedPreview = preview
    zoomedThread = neighbor
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { path[path.count - 1] = .thread(neighbor) }
    return true
  }

  // the undo and send bars over a page with no list, as Android shows them over every page.
  private var pageBars: some View {
    UndoBar(model: model, onOutbox: showOutbox).padding(.horizontal, 16)
  }

  // shows the Outbox in place of what is open, as the send bar's View does: More with it pushed.
  private func showOutbox() {
    model.show(.outbox)
    follow(.outbox)
  }

  // the search tab's screen, started over by each new `searchStart`.
  private var searchRoot: some View {
    SearchScreen(
      model: model, actions: actions, initialQuery: searchStart.query, typing: searchStart.typing
    )
    .id(searchStart.id)
    .environment(\.editMode, editMode)
    .environment(\.threadZoom, ThreadZoom(namespace: zoomSpace, search: true))
    .safeAreaInset(edge: .bottom, spacing: 0) { bottomBars }
    .parkedStrip(model.sending)
    .navigationTitle(editing ? selectedTitle : "Search")
    .toolbar(editing ? .hidden : .automatic, for: .tabBar)
    .toolbar {
      if editing {
        selectionTopBar
        selectionBottomBar
      }
    }
  }

  @ViewBuilder
  private func settingsDestination(_ route: Route) -> some View {
    switch route {
    case .settings:
      SettingsScreen(app: app, model: model)
    case .encryption:
      EncryptionScreen(model: model) { path.append(.address(pointAtRetry: false)) }
    case .address(let pointAtRetry):
      AddressScreen(model: model, pointAtRetry: pointAtRetry) {
        openSearch(Self.confirmationSearch)
      }
    case .signature:
      SignatureScreen(model: model)
    case .labels:
      LabelsScreen(model: model)
    case .filters:
      FiltersScreen(model: model, onShow: actions.search)
    case .thread, .list, .bundle: EmptyView()
    }
  }

  // a made-up photo for the demo: hills under a sky, drawn here.
  private static func demoPhoto() -> Data {
    #if canImport(UIKit)
      let size = CGSize(width: 1200, height: 800)
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
        UIColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1).setFill()
        context.fill(CGRect(origin: .zero, size: size))
        UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1).setFill()
        UIBezierPath(ovalIn: CGRect(x: 820, y: 120, width: 180, height: 180)).fill()
        UIColor(red: 0.35, green: 0.6, blue: 0.4, alpha: 1).setFill()
        let hills = UIBezierPath()
        hills.move(to: CGPoint(x: 0, y: 800))
        hills.addLine(to: CGPoint(x: 0, y: 520))
        hills.addQuadCurve(to: CGPoint(x: 600, y: 480), controlPoint: CGPoint(x: 300, y: 300))
        hills.addQuadCurve(to: CGPoint(x: 1200, y: 460), controlPoint: CGPoint(x: 900, y: 340))
        hills.addLine(to: CGPoint(x: 1200, y: 800))
        hills.close()
        hills.fill()
      }
      return image.pngData() ?? Data()
    #else
      return Data()
    #endif
  }

  private func openDemoScreen() {
    guard let screen = app.demoScreen else { return }
    app.demoScreen = nil
    model.setFocus(screen == .focus)
    switch screen {
    case .inbox, .signin: break
    case .more: pick(.more)
    case .moreLabel:
      pick(.more)
      path = [.list(.label("Label_travel"))]
    case .thread: path = [.thread("t-dinner")]
    case .letter: path = [.thread("t-q4")]
    case .wide: path = [.thread("t-build")]
    case .invite: path = [.thread("t-invite")]
    case .snooze, .snoozeDate, .snoozeTime:
      snoozeStep = screen == .snooze ? .menu : .date
      snoozeClockOpen = screen == .snoozeTime
      snoozing = .thread("t-q4", title: "Q4 planning doc — comments welcome")
    case .snoozeTodo, .snoozeRepeat:
      snoozeStep = screen == .snoozeRepeat ? .repeatRule : .menu
      snoozing = .todo("todo-bike", title: "Call the bike shop about the tune-up")
    case .compose:
      model.sending.open(
        ComposeRequest(
          draft: Draft(
            to: [Person(name: "Priya Natarajan", email: "priya@lattice.example")],
            subject: "Lunch next week?",
            body:
              "Hi Priya,\n\nAre you free for lunch on Tuesday? There's a new ramen place by the "
              + "park I've been wanting to try. My treat for all the offsite planning!")))
    case .composeParked:
      var draft = Draft(
        to: [Person(name: "Priya Natarajan", email: "priya@lattice.example")],
        subject: "Lunch next week?", body: "Hi Priya,")
      draft.localId = "demo-parked"
      // parked as it opens: parked while its sheet is still coming up, the sheet stays up over
      // the strip.
      var request = ComposeRequest(draft: draft)
      request.edited = true
      model.sending.open(request)
      model.sending.park(request)
    case .composePhoto:
      var draft = Draft(
        to: [Person(name: "Priya Natarajan", email: "priya@lattice.example")],
        subject: "The view from the trail",
        body:
          "Hi Priya,\n\nMade it to the top this morning:\n![summit](cid:summit@inbox)\nWorth it!")
      draft.attachments = [
        DraftAttachment(
          filename: "summit.png", mimeType: "image/png", data: Self.demoPhoto(),
          contentId: "summit@inbox")
      ]
      model.sending.open(ComposeRequest(draft: draft))
    case .composeSuggest:
      var request = ComposeRequest(draft: Draft())
      request.typed = [.to: "ma"]
      model.sending.open(request)
    case .schedule:
      model.sending.open(
        ComposeRequest(
          draft: Draft(
            to: [Person(name: "Maya Chen", email: "maya.chen@example.com")], subject: "Lisbon plans"
          ),
          schedule: true))
    case .reply:
      path = [.thread("t-dinner")]
      Task {
        if let thread = try? await model.backend.thread(id: "t-dinner"),
          let last = thread.messages.last
        {
          model.sending.answer(.replyAll, to: last, threadId: thread.id)
        }
      }
    case .forward:
      path = [.thread("t-invoice")]
      Task {
        if let thread = try? await model.backend.thread(id: "t-invoice"),
          let first = thread.messages.first
        {
          model.sending.answer(.forward, to: first, threadId: thread.id)
        }
      }
    case .search: openSearch("from:maya lisbon")
    case .searchEncrypted: openSearch("lockbox")
    case .searchTag: openSearch("", typing: "#travel lisbon #")
    case .searchOperator: openSearch("", typing: "from:maya in:")
    case .searchKeyboard: openSearch("")
    case .searchSelect:
      openSearch("lisbon")
      Task {
        try? await Task.sleep(for: .seconds(2))
        model.selected = Array(model.searchList.state.selectableKeys.prefix(2))
      }
    case .settings: path = [.settings]
    case .address: path = [.settings, .address(pointAtRetry: false)]
    case .addressPick:
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.account.hafaAddress = nil
        model.account.addressSetup = nil
        path = [.settings, .address(pointAtRetry: false)]
      }
    case .signature: path = [.settings, .signature]
    case .privacy:
      path = [.settings]
      demoPage = .privacy
    case .filters: path = [.settings, .filters]
    case .labels: path = [.settings, .labels]
    case .labelSheet: labeling = LabelTarget(threadIds: ["t-dinner"])
    case .labelSettings: labelSettings = LabelSettingsTarget(labelId: "Label_travel")
    case .todos: model.show(.todos)
    case .snoozed: model.show(.snoozed)
    case .done: model.show(.done)
    case .todoEdit:
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.startEditingTodo("todo-cleaning")
      }
    case .todoTags:
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.newTodo()
        if let id = model.editingTodoId {
          try? await Task.sleep(for: .milliseconds(500))
          model.editTodoText(id, "Plan the trip #")
        }
      }
    case .todoHighlight:
      Task { await model.openTodo("todo-cleaning") }
    case .emailTodo:
      path = [.thread("t-q4")]
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.startEmailTodo("t-q4")
      }
    case .drafts: model.show(.drafts)
    case .outbox: model.show(.outbox)
    case .draft:
      Task {
        await model.sending.openDraft("draft-contract")
      }
    case .undoBar:
      Task {
        try? await Task.sleep(for: .seconds(1))
        if let first = model.inboxRows.last { model.done([first.thread.summary.id], todos: []) }
        model.sending.showNotice("This draft opens once you're back online.")
      }
    case .addressNotice:
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.account.addressSetup = SetupState(
          status: "pending", errorCode: "confirm-by-hand", updatedAt: Date().epochMs)
      }
    case .emptyInbox:
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.done(
          model.inboxRows.map(\.thread.summary.id),
          todos: model.account.todos.filter { !$0.done }.map(\.id))
        model.undo = nil
      }
    case .bundle, .bundleMore, .bundleEnd:
      Task {
        try? await Task.sleep(for: .seconds(1))
        model.list.send(.tap(key: ListRowKey.bundle("CATEGORY_PROMOTIONS")))
        guard screen != .bundle else { return }
        try? await Task.sleep(for: .milliseconds(500))
        if screen == .bundleEnd { model.list.send(.showAll) }
        let inside = model.list.state.rows.compactMap { row -> String? in
          if case .thread(let item) = row, item.bundle != nil { item.key } else { nil }
        }
        if let last = inside.last { model.list.send(.reveal(key: last)) }
      }
    case .focus: break
    case .imagesBlocked: path = [.thread("t-coffee")]
    case .unsubscribe:
      path = [.thread("t-coffee")]
      Task {
        if let message = try? await model.backend.thread(id: "t-coffee").messages.last {
          model.unsubscribe(message) { _ in }
        }
      }
    case .older: path = [.thread("t-trip")]
    case .filter:
      demoFilter = true
      path = [.thread("t-dinner")]
    case .selectTodos:
      model.show(.todos)
      Task { await demoSelect(selectFirst: true) { ListRowKey.todoId($0) != nil } }
    case .encryption, .encryptionSetup, .encryptionLocked: path = [.settings, .encryption]
    case .encrypted, .encryptedLocked: path = [.thread("t-encrypted")]
    case .composeWarning:
      model.sending.open(
        ComposeRequest(
          draft: Draft(
            to: [
              Person(name: "Maya Chen", email: "maya.chen@example.com"),
              Person(name: "Priya Natarajan", email: "priya@lattice.example"),
            ], subject: "Trail map for Sunday",
            body: "Here it is: the loop starts at the north lot.")))
    case .sentPlain: path = [.thread("t-trail")]
    case .composeGmail:
      model.sending.open(
        ComposeRequest(
          draft: Draft(
            from: DemoMail.me,
            to: [
              Person(name: "Maya Chen", email: "maya.chen@example.com"),
              Person(name: "Jordan Park", email: "jordan@parkstudio.example"),
            ], subject: "Lease, signed",
            body: "Signed this morning. Copy attached once they countersign.")))
    case .composeEncrypted, .composeLocked, .composeNoKey:
      model.sending.open(
        ComposeRequest(
          draft: Draft(
            to: [
              Person(name: "Maya Chen", email: "maya.chen@example.com"),
              Person(name: "Jordan Park", email: "jordan@parkstudio.example"),
            ], subject: "Lease, signed",
            body: "Signed this morning. Copy attached once they countersign.")))
    case .offline: break
    case .offlineThread: path = [.thread("t-welcome")]
    case .attachments: path = [.thread("t-invoice")]
    case .select, .selectEnd:
      Task {
        await demoSelect { ListRowKey.threadId($0) != nil }
        if screen == .selectEnd, let last = model.activeList.state.selectableKeys.last {
          model.activeList.send(.reveal(key: last))
        }
      }
    }
  }

  // selects the first two rows `pick` takes once the list shows its rows (a slow launch shows
  // them late), again if the list drops them as it comes up. With `selectFirst`, Select comes a
  // moment before the rows, as a person's taps do; the Todos list shows no circles when both come
  // in one update.
  private func demoSelect(selectFirst: Bool = false, _ pick: (String) -> Bool) async {
    for _ in 0..<30 {
      try? await Task.sleep(for: .seconds(1))
      if model.selected.count == 2 { return }
      let keys = model.activeList.state.selectableKeys.filter(pick)
      guard !keys.isEmpty else { continue }
      if selectFirst && !selectMode {
        selectMode = true
      } else {
        model.selected = Array(keys.prefix(2))
      }
    }
  }
}

/// a small dot on a control's top corner, ringed in the page behind it, as Android's
/// `IndicatorDot`; it grows in and out.
private struct IndicatorDot: ViewModifier {
  var show: Bool
  var tone: Color
  var ring: Color
  var round: Bool

  func body(content: Content) -> some View {
    let shift: CGFloat = round ? 2 : 4 + 2
    content.overlay(alignment: .topTrailing) {
      if show {
        Circle().fill(tone).padding(2).background(ring, in: Circle())
          .frame(width: 12, height: 12)
          .offset(x: shift, y: -shift)
          .transition(.scale(scale: 0.3).combined(with: .opacity))
      }
    }
    .animation(.easeOut(duration: 0.15), value: show)
  }
}

extension View {
  /// mark this control with a dot in `tone` on its top corner while `show`; `round` puts it on a
  /// round control's edge.
  func indicatorDot(_ show: Bool, tone: Color, ring: Color, round: Bool = false) -> some View {
    modifier(IndicatorDot(show: show, tone: tone, ring: ring, round: round))
  }
}

/// the label of a More menu in a bar, an image in the bar's ink: given a plain label, a menu there
/// draws it white on some screens, which vanishes on light glass.
struct MoreLabel: View {
  @Environment(\.paper) private var paper

  var body: some View {
    Image(systemName: "ellipsis")
      .foregroundStyle(paper.text)
      .accessibilityLabel("More")
  }
}

/// a line above the inbox while the @hafa.cc address isn't set up, as Android's: what's wrong,
/// Fix it, and a button that hides it until something changes.
struct AddressNoticeLine: View {
  /// what's wrong.
  var text: String
  /// opens Settings › Address, pointing at Try again.
  var onFix: () -> Void
  /// hides it.
  var onDismiss: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 4) {
      Text("Your @hafa.cc address isn't set up. \(text)").font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
      Button(action: onFix) {
        Text("Fix it").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
          .padding(.horizontal, 8)
      }
      Button(action: onDismiss) {
        Image(systemName: "xmark").font(.system(size: 15, weight: .medium))
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel("Hide until something changes")
    }
    .foregroundStyle(paper.onSnoozeSoft)
    .padding(.leading, 16)
    .padding(.trailing, 4)
    .padding(.vertical, 4)
    .background(paper.snoozeSoft, in: RoundedRectangle(cornerRadius: 14))
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
  }
}

/// a calm line above the inbox while the @hafa.cc address is being set up and nothing is wrong,
/// as Android's.
struct AddressWorkingLine: View {
  /// the address being set up; empty when unknown.
  var address: String
  @Environment(\.paper) private var paper

  var body: some View {
    HStack(spacing: 12) {
      ProgressView().controlSize(.small)
      Text(
        "Setting up \(address.isEmpty ? "your @hafa.cc address" : address)… this can take a few minutes."
      )
      .font(.subheadline)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .foregroundStyle(paper.textSecondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(paper.muted, in: RoundedRectangle(cornerRadius: 14))
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}

/// what the list says while Gmail can't be reached, as Android's `OfflineMark`: "Offline", or
/// how many changes wait to be sent; VoiceOver hears the whole of it.
enum OfflineMark {
  /// what the list's subtitle shows.
  static func shown(waiting: Int) -> String {
    waiting == 0 ? "Offline" : "Offline · \(waiting) waiting"
  }

  /// what VoiceOver hears of it.
  static func said(waiting: Int) -> String {
    switch waiting {
    case 0: "Offline. Changes are sent when you're back online"
    case 1: "Offline. 1 change waiting to send"
    default: "Offline. \(waiting) changes waiting to send"
    }
  }
}

/// why a list, its next page or a thread didn't load, and Retry, as Android's `ListError`.
struct ListError: View {
  /// why it didn't load.
  var text: String
  /// tries again.
  var onRetry: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    VStack(spacing: 12) {
      Text(text).font(.subheadline).foregroundStyle(paper.textSecondary)
        .multilineTextAlignment(.center)
      Button("Retry", action: onRetry)
        .fontWeight(.semibold)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(paper.accent)
    }
  }
}

/// what an empty list shows, as Android's: loading, why it failed, or that nothing is there.
struct EmptyList: View {
  /// the session's mail.
  var model: MailModel
  @Environment(\.paper) private var paper

  var body: some View {
    VStack(spacing: 16) {
      if loading {
        ProgressView()
      } else if model.view == .todos {
        VStack(spacing: 4) {
          Text("Nothing to do.").font(.subheadline).foregroundStyle(paper.text)
          Text("Snoozed and done todos are in Snoozed and Done.").font(.footnote)
            .foregroundStyle(paper.textSecondary)
        }
        .multilineTextAlignment(.center)
      } else if let error = model.listError {
        ListError(text: error) { Task { await model.retryList() } }
      } else if model.view == .inbox && model.focusOn {
        let hidden = model.focusedInbox.hidden
        Text(
          hidden > 0
            ? "Nothing pinned right now. Focus is hiding \(focusHiddenText(hidden))."
            : "Nothing pinned right now."
        )
        .font(.subheadline).foregroundStyle(paper.textSecondary).multilineTextAlignment(.center)
        Button {
          model.setFocus(false)
        } label: {
          Label("Turn off focus", systemImage: "viewfinder")
            .font(.subheadline.weight(.semibold)).foregroundStyle(paper.accentStrong)
        }
      } else {
        if model.view == .inbox { EmptyInboxPicture() }
        Text(emptyText(model.view)).font(.subheadline).foregroundStyle(paper.textSecondary)
          .multilineTextAlignment(.center)
      }
    }
    .padding(.top, 64)
    .padding(.horizontal, 24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  // before the list's first answer; for Snoozed and Todos, until the todos and the emails they
  // need are read.
  private var loading: Bool {
    switch model.view {
    case .snoozed, .todos: !model.account.todosLoaded || model.loading
    case .outbox: false
    default: model.loading || (model.lists[model.view] == nil && model.listError == nil)
    }
  }
}

/// the empty-list line for a view, as Android's.
func emptyText(_ view: MailView) -> String {
  switch view {
  case .inbox: "All done. Nothing in your inbox."
  case .snoozed: "Nothing snoozed."
  case .search(let query):
    SearchScopeRules.todosOnly(query)
      ? "No todos match that search." : "No mail matches that search."
  default: "Nothing here."
  }
}

/// the empty inbox's picture, as Android's: a sun on the horizon in the accent, with a few lines
/// of ground.
struct EmptyInboxPicture: View {
  @Environment(\.paper) private var paper

  var body: some View {
    Canvas { context, size in
      let unit = size.width / 160
      func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
      let center = point(80, 88)
      let stroke = StrokeStyle(lineWidth: 3 * unit, lineCap: .round)
      var sky = context
      sky.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: 88 * unit)))
      sky.fill(
        Path(
          ellipseIn: CGRect(
            x: center.x - 30 * unit, y: center.y - 30 * unit, width: 60 * unit, height: 60 * unit)),
        with: .color(paper.accent.opacity(0.2)))
      for index in 0..<7 {
        let angle = (10 + Double(index) * (160 / 6)) * .pi / 180
        let direction = CGPoint(x: cos(angle), y: -sin(angle))
        var ray = Path()
        ray.move(
          to: CGPoint(x: center.x + direction.x * 36 * unit, y: center.y + direction.y * 36 * unit))
        ray.addLine(
          to: CGPoint(x: center.x + direction.x * 46 * unit, y: center.y + direction.y * 46 * unit))
        context.stroke(ray, with: .color(paper.accent), style: stroke)
      }
      for (from, to) in [((16, 88), (144, 88)), ((52, 100), (76, 100)), ((86, 108), (112, 108))] {
        var line = Path()
        line.move(to: point(CGFloat(from.0), CGFloat(from.1)))
        line.addLine(to: point(CGFloat(to.0), CGFloat(to.1)))
        context.stroke(line, with: .color(paper.faint), style: stroke)
      }
    }
    .frame(width: 160, height: 120)
    .accessibilityHidden(true)
  }
}

/// the bars at the bottom, as Android's: a sending notice stacked over the undo pill, which
/// offers to take back the last action while the model keeps it on offer.
struct UndoBar: View {
  /// the session's mail.
  var model: MailModel
  /// shows the Outbox, closing what is open over the lists.
  var onOutbox: () -> Void
  @Environment(\.paper) private var paper

  private func symbol(_ kind: UndoKind) -> String {
    switch kind {
    case .snooze: "clock"
    case .pin: "pin"
    case .done: "checkmark"
    case .spam: "exclamationmark.octagon"
    case .notSpam: "tray"
    case .delete, .trash: "trash"
    case .move: "arrow.up.arrow.down"
    case .label: "tag"
    case .read: "envelope.open"
    case .unread: "envelope.badge"
    }
  }

  var body: some View {
    VStack(spacing: 8) {
      if let notice = model.sending.notice {
        SendBar(notice: notice, sending: model.sending) {
          model.sending.dismissNotice()
          onOutbox()
        }
      }
      if let undo = model.undo {
        HStack(spacing: 8) {
          Image(systemName: symbol(undo.kind)).font(.system(size: 14))
          Text(undo.text).font(.subheadline).lineLimit(2)
          Button("Undo") { model.undoLast() }
            .font(.subheadline.weight(.semibold))
            // the button keeps its word whole; the text beside it wraps instead.
            .fixedSize()
            .foregroundStyle(paper.snackbarAccent)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
        }
        .foregroundStyle(paper.onSnackbar)
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
        .background(paper.snackbar, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
      }
    }
    .animation(.snappy, value: model.undo?.id)
    .animation(.snappy, value: model.sending.notice)
  }
}

/// the dark bar about sending, as Android's `SendBar`: Undo for a send waiting or a draft just
/// discarded, View for a send that didn't go, and a kept draft opens on a tap.
struct SendBar: View {
  /// what it says.
  var notice: SendNotice
  /// sending, which Undo and a tap go to.
  var sending: Sending
  /// shows the Outbox.
  var onView: () -> Void
  @Environment(\.paper) private var paper

  private var symbol: String {
    switch notice {
    case .scheduled: "clock"
    case .failed: "exclamationmark.circle"
    case .sent: "checkmark"
    case .discarded: "trash"
    default: "paperplane"
    }
  }

  private var isFailed: Bool {
    if case .failed = notice { true } else { false }
  }

  private var undo: (() -> Void)? {
    switch notice {
    case .sending(let outboxId, let localId, _), .scheduled(let outboxId, let localId, _, _):
      { sending.undoSend(outboxId: outboxId, localId: localId) }
    case .discarded(let localId): { sending.undoDiscard(localId) }
    default: nil
    }
  }

  var body: some View {
    let row = HStack(spacing: 8) {
      Image(systemName: symbol).font(.system(size: 14))
      Text(notice.label(now: Date().epochMs)).font(.subheadline).lineLimit(2)
        .frame(maxWidth: 260, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
      if let undo {
        Button("Undo", action: undo)
          .font(.subheadline.weight(.semibold))
          .fixedSize()
          .foregroundStyle(paper.snackbarAccent)
          .padding(.horizontal, 12)
          .frame(minHeight: 40)
      } else if isFailed {
        Button("View", action: onView)
          .font(.subheadline.weight(.semibold))
          .fixedSize()
          .foregroundStyle(paper.snackbarAccent)
          .padding(.horizontal, 12)
          .frame(minHeight: 40)
      }
    }
    .foregroundStyle(paper.onSnackbar)
    .padding(.leading, 16)
    .padding(.trailing, undo == nil && !isFailed ? 16 : 4)
    .frame(minHeight: 48)
    .background(paper.snackbar, in: Capsule())
    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    .transition(.move(edge: .bottom).combined(with: .opacity))
    if case .saved(let localId) = notice {
      Button {
        sending.reopenDraft(localId)
      } label: {
        row
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the draft")
    } else {
      row
    }
  }
}

/// the snooze sheet's title for the selection, as Android's: how many threads, todos, or items
/// of both.
func snoozeSelectionTitle(threads: Int, todos: Int) -> String {
  let count = threads + todos
  let noun =
    todos == 0
    ? (count == 1 ? "thread" : "threads")
    : threads == 0 ? (count == 1 ? "todo" : "todos") : "items"
  return "Snooze \(count) \(noun)"
}

/// how many rows focus mode hides, in words.
func focusHiddenText(_ hidden: Int) -> String {
  hidden == 1 ? "1 item that isn't pinned" : "\(hidden) items that aren't pinned"
}

/// what the list's foot says while focus mode hides rows, with Show everything.
struct FocusFooter: View {
  /// how many rows it hides.
  var hidden: Int
  /// turns focus mode off.
  var onShowEverything: () -> Void
  @Environment(\.paper) private var paper

  var body: some View {
    VStack(spacing: 4) {
      Text("Focus is hiding \(focusHiddenText(hidden)).")
        .font(.footnote).foregroundStyle(paper.textSecondary).multilineTextAlignment(.center)
      Button("Show everything", action: onShowEverything)
        .font(.subheadline.weight(.semibold)).foregroundStyle(paper.accentStrong)
        .buttonStyle(.borderless)
    }
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
    .padding(.vertical, 12)
  }
}

/// threads whose labels are being chosen: the selection's, or the open thread.
struct LabelTarget: Identifiable {
  /// the threads.
  var threadIds: [String]
  /// the todos, which carry a label as a `#tag`.
  var todoIds: [String] = []
  /// whether they are the selection, which a category pick ends, and closing after a change.
  var selection = false
  /// the sheet's key.
  var id: [String] { threadIds + todoIds }
}

extension View {
  /// the parked composer's strip at the bottom, with this view above it.
  func parkedStrip(_ sending: Sending) -> some View {
    safeAreaInset(edge: .bottom, spacing: 0) {
      if let parked = sending.composer, sending.parked {
        ParkedStrip(draft: parked.draft) { sending.unpark() }
      }
    }
  }
}

// what, changed, has the hardware keys' catcher take the keys again, as Android's `ListKeys`
// refocuses on its view and open thread.
private struct KeyRefocus: Equatable {
  var tab: AppTab
  var path: [Route]
  var view: MailView
  var open: String?
}

/// haptics confirming a done, a snooze, a send and each change to the selection.
private struct ActionHaptics: ViewModifier {
  var model: MailModel

  func body(content: Content) -> some View {
    content
      .sensoryFeedback(trigger: model.actionFeedback) { _, feedback in
        feedback?.kind == .snooze ? .impact(weight: .medium) : .success
      }
      .sensoryFeedback(.success, trigger: model.sending.sent)
      .sensoryFeedback(.selection, trigger: model.selected)
  }
}
