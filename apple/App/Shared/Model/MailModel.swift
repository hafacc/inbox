import Foundation
import InboxCore
import Observation

/// one thread as an undo puts it back: its labels and snooze before the action.
struct UndoItem: Identifiable, Hashable {
  /// thread id.
  var id: String
  /// its labels before the action, in a fixed order.
  var labelIds: [String]
  /// its snooze before the action.
  var snooze: ThreadSnoozeDoc?
}

/// an action that can still be undone: what it did (InboxCore's `UndoKind`), the threads and
/// todos as they were, and what else taking it back undoes.
struct UndoEntry: Identifiable {
  /// a fresh id per action, so a new one restarts the bar's timer.
  let id = UUID()
  /// what the action did.
  var kind: UndoKind
  /// the threads it changed, as they were.
  var items: [UndoItem] = []
  /// the todos it changed, as they were.
  var todos: [Todo] = []
  /// the copies of repeating todos it made, which undo deletes.
  var spawned: [Todo] = []
  /// the email todos it deleted, as they were.
  var emailTodos: [EmailTodo] = []
  /// whether a pin action pinned rather than unpinned.
  var pinned = false
  /// the labels a label change touched, which undo puts back; nil for the kind's own.
  var labels: [String]?
  /// takes back what else it did (learned times).
  var extra: (@MainActor () -> Void)?

  /// what the undo bar says.
  var text: String {
    Undo.undoText(kind, count: items.count + todos.count + emailTodos.count, pinned: pinned)
  }
}

/// a thread for the screen to close or open again: Send & done closes the open thread it marked
/// done, and undoing the send opens it again when no thread is open.
struct SendDoneRoute: Equatable {
  /// tells one request from another for the same thread.
  let id = UUID()
  /// the thread's row key.
  var threadId: String
  /// whether to open it; else to close it.
  var open: Bool
}

/// a session's mail as the screens show it, as Android's `MailModel` and `MailState`.
///
/// it holds the lists, the account's Firestore state, and every action, applied here at once and
/// then sent to the backend. Lists are laid out by InboxCore's `ListModel` and `TodosView`, snoozes
/// read by `ThreadSnooze`, undo by `Undo`, selection by `Selection` and search by `Search` and
/// `SearchScopeRules`.
@MainActor
@Observable
final class MailModel {
  /// where the mail comes from.
  let backend: any MailBackend
  /// encrypted mail: the key, its unlock, recipients' keys.
  let encryption: Encryption
  /// the account's address.
  var email: String { backend.email }

  /// the list shown.
  var view: MailView = .inbox
  /// the account's labels.
  var labels: [MailLabel] = []
  /// whether Gmail's labels have been read; until then `labels` holds only the device's own.
  var labelsLoaded = false
  /// the account's Firestore state.
  var account = AccountState()
  /// every thread read so far, by id.
  var threads: [String: ThreadSummary] = [:]
  /// each list's thread ids, newest first.
  var lists: [MailView: [String]] = [:]
  /// each list's next page token.
  var nextPages: [MailView: String] = [:]
  /// each inbox bundle's thread ids, by label id.
  var bundleIds: [String: [String]] = [:]
  /// each inbox bundle's next page token, while Gmail has more of its threads, by label id.
  private(set) var bundleNext: [String: String] = [:]
  /// the bundles whose next page is on its way, by label id.
  private(set) var bundlesLoading: Set<String> = []
  /// why each bundle's last next page didn't load, by label id.
  private(set) var bundleErrors: [String: String] = [:]
  // bundles whose own list came back this session, which the inbox's own list leaves out.
  private var bundlesFetched: Set<String> = []
  // bundles paged past their first page, whose later pages a refresh keeps.
  private var bundlesPaged: Set<String> = []
  // the query the inbox's next page token belongs to.
  private var inboxTokenQuery = ""
  /// the lists loading now.
  private(set) var loadingLists: Set<MailView> = []
  /// why each list, or its next page, couldn't load, by list.
  private(set) var listErrors: [MailView: String] = [:]
  /// whether the shown list is loading.
  var loading: Bool { loadingLists.contains(view) }
  /// why the shown list, or its next page, couldn't load.
  var listError: String? { listErrors[view] }
  /// the shown list's use: its open bundle, selection and open thread (InboxCore's `ListState`).
  let list = ListController()
  /// the open search's use of its rows, as `list` is the shown list's.
  let searchList = ListController()
  /// the places the inbox holds for its open bundle and thread, and for the keyboard-focused
  /// row's pinning, until they close (`HeldPlaces`), as Android's list does: acting inside an open
  /// bundle never dissolves it under the user.
  private(set) var held = HeldPlaces.none
  @ObservationIgnored private var heldRelease: Task<Void, Never>?
  /// how long a closed bundle or thread keeps its place, so its close plays out first.
  @ObservationIgnored var heldReleaseDelay: Duration = .milliseconds(500)
  /// whether search is open over the shown list, so selection, undo and todos act on its rows.
  private(set) var searchOpen = false
  /// the list rows are acted on in: the search's while it is open, else the shown list's.
  var activeList: ListController { searchOpen ? searchList : list }
  /// the last action, while it can be undone: each change to it is on offer for `undoLifetime`;
  /// once it can't be, the lists hear the offer ran out.
  var undo: UndoEntry? {
    didSet {
      undoExpiry?.cancel()
      if let id = undo?.id {
        let lifetime = undoLifetime
        undoExpiry = Task { [weak self] in
          try? await Task.sleep(for: lifetime)
          guard !Task.isCancelled, let self, self.undo?.id == id else { return }
          self.undo = nil
        }
      } else if oldValue != nil {
        for controller in [list, searchList] { controller.send(.undoExpired) }
      }
    }
  }
  /// how long an undo stays on offer, as Android's `UNDO_MS`.
  @ObservationIgnored var undoLifetime: Duration = .seconds(5)
  @ObservationIgnored private var undoExpiry: Task<Void, Never>?
  /// contact photo URLs (without a size) by address key; saved contacts win.
  private(set) var contactPhotos: [String: String] = [:]
  /// contact photo URLs that failed to load; not tried again until the next read.
  private(set) var failedPhotos: Set<String> = []
  /// the account's contacts, saved and other, as last read.
  private(set) var contacts: [Contact] = []
  // when the contacts were last read.
  @ObservationIgnored private var contactsReadAt: Date?
  /// compose and send: the composer, drafts on the device and sends through the Outbox.
  let sending: Sending
  /// the time lists are laid out for, moved on each minute.
  var now = Date()
  /// the searches run lately, newest first (InboxCore's `RecentSearches`), kept on the device.
  var recentSearches: [String] = []
  /// the search shown, as typed.
  var searchQuery = ""
  /// the threads the search lists, before the list's filter.
  var searchThreadIds: [String] = []
  /// whether the last search was answered from the mail loaded on the device.
  var searchedOffline = false
  /// whether a search is running.
  var searching = false
  /// whether the search is still looking inside encrypted mail.
  var searchingEncrypted = false
  // the Gmail query the shown search's next pages are fetched with.
  @ObservationIgnored private var searchGmailQuery: String?
  /// snoozed threads newer mail arrived in the inbox in, which read as not snoozed.
  var woken: Set<String> = []
  /// snoozed threads newer mail reached outside the inbox, still snoozed.
  var skippedInbox: Set<String> = []
  /// whether this device has focus mode on.
  ///
  /// focus mode shows only pinned mail and todos in the inbox.
  var focusOn: Bool
  /// the inbox's pinned threads, listed for focus mode.
  var focusIds: [String] = []
  /// the selected rows of the list in use (`activeList`), by row key, in the order they were
  /// selected.
  var selected: [String] {
    get { activeList.state.selection }
    set { activeList.select(newValue) }
  }
  /// the last done or snooze, which the screen confirms with haptics.
  private(set) var actionFeedback: ActionFeedback?
  /// where unsubscribing from each message stands, by message id, for the session.
  var unsubscribeSteps: [String: UnsubscribeStep] = [:]
  /// a thread a notification asked to open, until the screen opens it.
  var notificationOpen: NotificationOpen?
  /// a thread Send & done or its undo asks the screen to close or open, until the screen does.
  var sendDoneRoute: SendDoneRoute?
  /// whether Gmail can't be reached, as the last call and the device's network say
  /// (`GmailPace.offlineAfter`); the list's subtitle shows it.
  var offline = false
  /// what the mail saved on this device holds, for Settings.
  var savedMail = SavedMailInfo()
  /// runs when a change has to wait for Gmail, so it is sent later, in the background too.
  var onPendingChanges: (() -> Void)?
  /// whether answering a message offers Reply all, by message id, as snooze reminders learned it.
  @ObservationIgnored var replyAllByMessage: [String: Bool] = [:]
  /// the run carrying the todos' tags through pending label renames, while one runs.
  @ObservationIgnored var retagRun: Task<Void, Never>?
  /// runs with threads whose notifications go: read, done, snoozed or opened here.
  @ObservationIgnored var onClearNotifications: (([String]) -> Void)?
  /// runs after each reload, so notifications that no longer apply go.
  @ObservationIgnored var onReloaded: (() -> Void)?
  /// runs with a thread whose change made from a notification Gmail refused for good.
  var onNotificationChangeRefused: ((String) -> Void)?
  /// the todo whose text is open to edit, its own or an email's (by the email todo's id).
  var editingTodoId: String?
  /// a new todo being written, shown but not saved until it has text.
  var freshTodo: Todo?
  /// a new email todo being written, shown but not saved until it has text.
  var freshEmailTodo: EmailTodo?
  /// typing not saved yet, by todo id.
  var todoTyping: [String: String] = [:]
  /// the todo opened from its reminder, highlighted for a moment.
  var highlightTodoId: String?
  /// a todo row the list scrolls to once: a new one, or one opened from its reminder.
  var revealTodoId: String?
  /// the todo being edited and its text when the edit began (nil for a new one).
  @ObservationIgnored var todoEditStart: (id: String, text: String?)?
  /// saves of typing waiting for it to pause, by todo id.
  @ObservationIgnored var todoSaveTimers: [String: Task<Void, Never>] = [:]
  /// the copy of the todo being edited that the lists place it by (`TodoList.heldInPlace`).
  @ObservationIgnored var heldTodo: Todo?
  /// the todo being edited as it was when `heldTodo` was last taken.
  @ObservationIgnored var heldTodoBefore: Todo?

  /// changes waiting for Gmail.
  let queue: ChangeQueue
  private var updates: Task<Void, Never>?
  /// follows the account's admin claim into `encryption.available`.
  private var adminWatch: Task<Void, Never>?
  private var ticker: Task<Void, Never>?
  /// set once ``stop()`` ran: a reload, sync or retag under way goes no further.
  @ObservationIgnored private(set) var ended = false
  private static let recentSearchesKey = "recentSearches"
  private static let focusKey = "focus.on"
  /// how many pages of history one check for newer mail reads, as Android's.
  static let historyPagesPerCheck = 5

  /// a history scan the page limit cut short, which the next check goes on with.
  private struct WakeScan {
    var start: String
    var records: [ScannedRecord] = []
    var pageToken: String?
  }

  private var wakeScan: WakeScan?
  private var wakeChecking = false
  private var wakeCheckAgain = false
  private var networkKey: UUID?
  private var listsReloading = false
  private var listsReloadAgain = false

  /// a model over `backend`.
  init(backend: any MailBackend) {
    self.backend = backend
    encryption = Encryption(backend: backend)
    queue = ChangeQueue(backend: backend, store: backend.queueStore)
    sending = Sending(backend: backend, encryption: encryption)
    backend.decrypter = encryption
    recentSearches = UserDefaults.standard.stringArray(forKey: Self.recentSearchesKey) ?? []
    focusOn = UserDefaults.standard.bool(forKey: Self.focusKey)
    savedMail = backend.savedMail
    backend.onConnection = { [weak self] event in self?.noteConnection(event) }
    backend.onSavedMailChange = { [weak self] listsChanged in
      guard let self else { return }
      self.savedMail = self.backend.savedMail
      if listsChanged { Task { await self.reloadLists() } }
    }
    queue.onLoaded = { [weak self] in self?.showQueued() }
    queue.onRefused = { [weak self] threadId, fromNotification, error in
      self?.changeRefused(threadId, fromNotification: fromNotification, error: error)
    }
    queue.onNotice = { [weak self] text in self?.sending.showNotice(text) }
    queue.onMatched = { [weak self] ids, add, remove in
      self?.modifyAll(ids, add: add, remove: remove)
    }
    queue.onPending = { [weak self] in self?.onPendingChanges?() }
    queue.onAccountChanged = { [weak self] in self?.relabel() }
    queue.onLabelMade = { [weak self] localId, gmailId in self?.labelMade(localId, gmailId) }
    queue.onFilterMade = { [weak self] localId, gmailId in self?.madeIds[localId] = gmailId }
    queue.onMakeRefused = { [weak self] localId in self?.makeRefused(localId) }
    queue.onLabelsSent = { [weak self] in
      Task {
        guard let self, let fresh = try? await self.backend.labels() else { return }
        self.gmailLabels = fresh
        self.labelsLoaded = true
        self.relabel()
      }
    }
    queue.onFiltersSent = { [weak self] in
      Task {
        guard let self, self.gmailFilters != nil else { return }
        try? await self.loadFilters()
      }
    }
    sending.onPending = { [weak self] in self?.onPendingChanges?() }
    list.onStep = { [weak self] in self?.listStepped() }
    sending.mail = self
    sending.scheduledSaved = { [weak self] in Task { await self?.reload() } }
  }

  /// how many changes wait to be sent to Gmail, for the offline mark.
  var waitingChanges: Int { queue.changes.count }

  /// what signing out would lose (InboxCore's `SignOut.signOutWarning`), nil when nothing is
  /// waiting: changes, and drafts on the device not yet in Gmail as they stand.
  var signOutWarning: String? {
    SignOut.signOutWarning(changes: queue.unsynced, drafts: sending.unsynced)
  }

  /// wait until the changes kept on the device from before are read.
  func queueReady() async {
    await queue.ready()
  }

  /// send what waits for Gmail, as Android's flush: label changes in order, then drafts and the
  /// sends waiting on them; returns whether nothing is left.
  @discardableResult
  func sendQueued() async -> Bool {
    sending.refresh()
    let changesSent = await queue.flush()
    let draftsSent = await sending.flush()
    return changesSent && draftsSent
  }

  /// send the changes waiting for Gmail within `limit`; whether none is left.
  ///
  /// a notification's action or the app leaving the screen has little time. What is left is sent
  /// later.
  func sendQueued(within limit: Duration) async -> Bool {
    await queue.ready()
    Task { await sendQueued() }
    let clock = ContinuousClock()
    let deadline = clock.now + limit
    while queue.unsynced + sending.unsynced > 0 && clock.now < deadline {
      try? await Task.sleep(for: .milliseconds(200))
    }
    let done = queue.unsynced + sending.unsynced == 0
    if !done { onPendingChanges?() }
    return done
  }

  // lays the queue, once read, over the rows already shown.
  private func showQueued() {
    for id in Set(queue.changes.map(\.threadId)) {
      if let summary = threads[id] { threads[id] = queue.withQueued(summary) }
    }
  }

  // gmail refused a thread's change for good: it was dropped, the row shows Gmail's labels again,
  // and the user is told (by a notification for one made from a notification).
  private func changeRefused(_ threadId: String, fromNotification: Bool, error: Error) {
    for controller in [list, searchList] {
      controller.send(.restore(keys: [ListRowKey.thread(threadId)]))
    }
    Task {
      if let fresh = try? await backend.summaries(ids: [threadId], priority: .visible) {
        remember(fresh)
      }
    }
    if fromNotification {
      onNotificationChangeRefused?(threadId)
    } else {
      sending.showNotice(
        "Couldn't change a conversation. Gmail said: \(ChangeQueue.said(error))")
    }
  }

  /// take what `event` says of the connection; coming back online loads what waited for it.
  func noteConnection(_ event: ConnectionEvent) {
    let after = GmailPace.offlineAfter(offline, event: event)
    guard after != offline else { return }
    offline = after
    if !after { Task { await reload() } }
  }

  // the shown list again once the saved copy changed under it; a change while one loads loads
  // it once more after.
  private func reloadLists() async {
    if listsReloading {
      listsReloadAgain = true
      return
    }
    listsReloading = true
    defer { listsReloading = false }
    repeat {
      listsReloadAgain = false
      switch view {
      case .search, .outbox: break
      default: await load(view)
      }
    } while listsReloadAgain
  }

  /// start following the account and load the inbox.
  func start() {
    guard updates == nil else { return }
    runRetags()
    encryption.onPreview = { [weak self] id, preview in
      self?.change(id) { $0.preview = preview }
    }
    encryption.onUnlocked = { [weak self] in
      guard let self else { return }
      self.encryption.wantPreviews(self.threads.values.filter(\.encrypted).map(\.id))
      self.sending.unlocked()
    }
    adminWatch = Task { [weak self, backend] in
      for await admin in backend.adminUpdates() {
        self?.encryption.available = admin
        self?.sending.availabilityKnown()
      }
    }
    updates = Task { [weak self, backend] in
      for await state in backend.accountUpdates() {
        guard let self else { return }
        self.account = state
        self.encryption.update(state)
        self.sending.accountChanged()
        self.relabel()
        Task { await self.checkWakeups() }
        try? await self.fetchMissing(Array(state.snoozes.keys) + Array(state.emailTodos.keys))
      }
    }
    ticker = Task { [weak self] in
      var ticks = 0
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(30))
        self?.now = Date()
        ticks += 1
        if ticks % 2 == 0 { await self?.syncSavedMail() }
      }
    }
    networkKey = NetworkWatch.shared.observe { [weak self] network in
      self?.noteConnection(network.online ? .networkUp : .networkDown)
      if network.online { Task { await self?.sendQueued() } }
    }
    sending.start()
    Task { await sendQueued() }
    Task { await reload() }
  }

  /// the device was unlocked after a launch before its first unlock: what the Keychain hid then
  /// (the encryption key, the drafts' key) is read now.
  func deviceUnlocked() {
    encryption.reloadKey()
    sending.deviceUnlocked()
  }

  /// wait until what ``stop()`` keeps on the device is written: the queued changes and the
  /// drafts.
  func stopped() async {
    await queue.saved()
    await backend.draftStore.written()
  }

  /// stop following the account, saving typing not saved yet.
  func stop() {
    ended = true
    flushTodoTyping()
    updates?.cancel()
    adminWatch?.cancel()
    ticker?.cancel()
    updates = nil
    adminWatch = nil
    ticker = nil
    retagRun?.cancel()
    retagRun = nil
    if let networkKey { NetworkWatch.shared.stopObserving(networkKey) }
    networkKey = nil
    queue.close()
    sending.close()
    // last: drafts are kept only while this device holds the key.
    encryption.forgetDevice()
  }

  /// bring the saved copy of mail up to date, as each minute and the app coming to the front
  /// do; lists built from it reload when it changed.
  func syncSavedMail() async {
    guard !ended else { return }
    await backend.syncSavedMail()
    savedMail = backend.savedMail
  }

  /// bring the saved copy up to date and wait for it, for the background refresh; whether it is
  /// filled and came back whole.
  func settleSavedMail() async -> Bool {
    let whole = await backend.savedMailSettled()
    savedMail = backend.savedMail
    return whole
  }

  /// save `days` days of mail besides the inbox on this device.
  func setSavedMailDays(_ days: Int) async {
    await backend.setSavedMailDays(days)
    savedMail = backend.savedMail
  }

  /// how many bytes the saved mail takes on this device.
  func savedMailBytes() async -> Int64 {
    await backend.savedMailBytes()
  }

  /// open a thread: from the device when it is saved, else from Gmail.
  ///
  /// a joined row's threads all open, shown as one (`RowJoins.merge`).
  func openThread(_ id: String) async throws -> MailThread {
    onClearNotifications?(threadsOf(id))
    return try await rowThread(id)
  }

  /// answers row `id` from its context menu: its newest received message, once loaded, opens in
  /// the composer as the open thread's Reply menu would (a reply, reply all or forward, by
  /// `kind`).
  func answerRow(_ kind: ComposeKind, _ id: String) {
    Task {
      do {
        let thread = try await rowThread(id)
        guard let last = thread.messages.last(where: { !$0.isDraft }) else { return }
        sending.answer(kind, to: last, threadId: last.threadId.isEmpty ? id : last.threadId)
      } catch {
        sending.showNotice(await threadFailure(error).text)
      }
    }
  }

  // row `id`'s threads fetched and joined into one.
  private func rowThread(_ id: String) async throws -> MailThread {
    var members: [MailThread] = []
    for member in threadsOf(id) {
      if member == id {
        members.append(try await backend.thread(id: member))
      } else if let other = try? await backend.thread(id: member) {
        members.append(other)
      }
    }
    return RowJoins.merge(members)
  }

  /// the saved copy of row `id`, read from the device alone.
  ///
  /// it is for drawing beside the open thread: no fetch, not marked read and not counted as opened;
  /// nil when one of its threads isn't saved.
  func savedPreview(_ id: String) async -> MailThread? {
    var members: [MailThread] = []
    for member in threadsOf(id) {
      guard let saved = await backend.savedThread(id: member) else { return nil }
      members.append(saved)
    }
    return members.isEmpty ? nil : RowJoins.merge(members)
  }

  /// whether a new-mail notification about thread `id` for mail that arrived at `arrivedAt` no
  /// longer applies (InboxCore's `NotificationRules.mailNotificationStale`).
  func notificationStale(_ id: String, arrivedAt: Date) -> Bool {
    let thread = threads[id].map {
      NotifiedThread(lastDate: $0.lastDate.epochMs, inInbox: $0.inInbox, unread: $0.unread)
    }
    let snoozed = if case .snoozed = snoozeState(id) { true } else { false }
    return NotificationRules.mailNotificationStale(
      arrivedAt: arrivedAt.epochMs, thread: thread, snoozed: snoozed)
  }

  /// what a list, its next page or a thread that failed to load says (InboxCore's
  /// `GmailErrors.errorText`).
  func errorText(_ error: Error) async -> String {
    GmailErrors.errorText(
      error, pausedUntil: await backend.gmailPausedUntil(), now: Date().epochMs,
      offline: ConnectionErrors.isUnreachable)
  }

  /// what an open thread that failed to load says, and after a usage limit how long until it is
  /// tried again (Gmail's pause, at least its first backoff).
  func threadFailure(_ error: Error) async -> (text: String, retryIn: Duration?) {
    if backend.isOffline(error) && !GmailErrors.isTimeout(error) {
      return ("This thread isn't saved on this device yet. It opens once you're back online.", nil)
    } else {
      let pausedUntil = await backend.gmailPausedUntil()
      let wait = max(pausedUntil - Date().epochMs, GmailPace.firstBackoffMs)
      return (
        await errorText(error),
        GmailErrors.isRateLimited(error) ? .milliseconds(wait) : nil
      )
    }
  }

  private var gmailLabels: [MailLabel] = []
  // threads with the DRAFT label, as Gmail counts them.
  private var draftLabelThreads = 0
  /// each label or filter made on the device that Gmail has made since, by its local id: Gmail's
  /// id, or nil for one Gmail refused.
  @ObservationIgnored var madeIds: [String: String?] = [:]
  /// gmail's filters as last read; nil until read.
  var gmailFilters: [GmailFilter]?

  /// show Gmail's labels with the edits waiting for it (`AccountQueue.labelsWithPending`) and
  /// their stored settings.
  func relabel() {
    let byId = Dictionary(gmailLabels.map { ($0.id, $0) }) { first, _ in first }
    let pending = AccountQueue.labelsWithPending(
      gmailLabels.map { label in
        QueueLabel(
          id: label.id, name: label.name, type: label.isSystem ? .system : .user,
          labelListVisibility: label.visibility.flatMap(LabelListVisibility.init(rawValue:)),
          color: label.color.map { QueueLabelColor(textColor: nil, backgroundColor: $0) })
      }, queue: queue.accountChanges)
    labels = pending.map { shown in
      var label =
        byId[shown.id]
        ?? MailLabel(
          id: shown.id, name: shown.name, isSystem: false, color: nil, sidebar: true,
          bundle: true, icon: nil, visibility: shown.labelListVisibility?.rawValue)
      if !label.isSystem {
        label.name = shown.name
        label.color = shown.color?.backgroundColor
      }
      return LabelDisplay.applying(account.labelPrefs[label.id], to: label)
    }
  }

  // gmail made a label made on the device: it shows under Gmail's id everywhere the local one
  // did, with the settings stored under the local one.
  private func labelMade(_ localId: String, _ gmailId: String) {
    madeIds[localId] = gmailId
    if let shown = labels.first(where: { $0.id == localId }),
      !gmailLabels.contains(where: { $0.id == gmailId })
    {
      var made = shown
      made.id = gmailId
      gmailLabels.append(made)
    }
    swapLabel(localId, to: gmailId)
    if case .object(let prefs) = account.labelPrefs[localId] {
      account.labelPrefs[gmailId] = .object(prefs)
      account.labelPrefs[localId] = nil
      perform { [backend] in
        try await backend.saveLabelPrefs(labelId: gmailId, patch: prefs)
        try await backend.deleteLabelPrefs(labelId: localId)
      }
    }
    if view == .label(localId) { show(.label(gmailId)) }
  }

  // gmail refused to make a label or filter made on the device: threads stop showing the label.
  private func makeRefused(_ localId: String) {
    madeIds[localId] = .some(nil)
    swapLabel(localId, to: nil)
  }

  // renames a label on the threads loaded, or takes it off them with `to` nil.
  private func swapLabel(_ from: String, to: String?) {
    for (id, summary) in threads where summary.labelIds.contains(from) {
      var changed = summary
      changed.labelIds.remove(from)
      if let to { changed.labelIds.insert(to) }
      threads[id] = changed
    }
  }

  /// label or filter ids as Gmail knows them: one made on the device that Gmail made since by
  /// Gmail's id, one Gmail refused left out.
  func gmailIds(_ ids: [String]) -> [String] {
    ids.compactMap { id in madeIds[id] ?? id }
  }

  /// read Gmail's filters again.
  func loadFilters() async throws {
    gmailFilters = try await backend.filters()
  }

  /// reload labels, bring the saved copy of mail up to date, reload the shown list, and check
  /// snoozed threads for newer mail.
  func reload() async {
    guard !ended else { return }
    await showSaved(view)
    if let fresh = try? await backend.labels(), !ended {
      gmailLabels = fresh
      labelsLoaded = true
      relabel()
    }
    if let drafts = try? await backend.draftThreadCount() { draftLabelThreads = drafts }
    guard !ended else { return }
    Task { await readContacts() }
    Task { await checkWakeups() }
    runRetags()
    await syncSavedMail()
    await load(view)
    guard !ended else { return }
    onReloaded?()
  }

  /// show another list; the todo being edited ends its edit.
  func show(_ view: MailView) {
    self.view = view
    held = .none
    list.send(.reset)
    setEditingTodo(nil)
    todoPages = 1
    Task { await load(view) }
  }

  /// search opened over the shown list, or closed, as Android's switch to and from its search
  /// view: the todo being edited ends its edit, the list left behind drops its selection, and an
  /// opened search starts with none.
  func setSearchOpen(_ open: Bool) {
    guard open != searchOpen else { return }
    setEditingTodo(nil)
    (searchOpen ? searchList : list).send(.clearSelection)
    searchOpen = open
    if open { searchList.send(.reset) }
  }

  // tells the list in use which rows of `threadIds` and `todoIds` the action just applied took
  // out of it, as Android's `carryOut` does: focus and the open thread move past them, and an
  // undo the action offered (one other than `undoBefore`) brings focus back to them.
  private func heardAct(threads threadIds: [String], todos todoIds: [String], undoBefore: UUID?) {
    let target = activeList
    let supply = supply(for: searchOpen ? .search(searchQuery) : view)
    let after = Set(Self.rowKeys(supply.sections.flatMap(\.items)))
    let keys = threadIds.map(ListRowKey.thread) + todoIds.map(ListRowKey.todo)
    let offered = undo != nil && undo?.id != undoBefore
    if offered { (searchOpen ? list : searchList).send(.undoExpired) }
    target.send(
      .act(
        removes: keys.filter { !after.contains($0) }, from: .row, undoable: offered,
        clearSelection: false))
    // an empty list draws no rows to take its layout from, so it takes it here.
    if supply.sections.isEmpty { target.supply(supply) }
  }

  private static func rowKeys(_ items: [ListItem]) -> [String] {
    items.flatMap { item -> [String] in
      if case .bundle(_, let bundled) = item { rowKeys(bundled) } else { [item.id] }
    }
  }

  // puts the list as the device last held it on screen, while it shows none yet, and for the
  // inbox its bundles.
  private func showSaved(_ view: MailView) async {
    if lists[view] == nil, let page = await backend.savedThreads(in: view), lists[view] == nil {
      remember(page.threads)
      lists[view] = page.threads.map(\.id)
      nextPages[view] = page.nextPageToken
    }
    guard view == .inbox else { return }
    for label in labels where label.bundle && bundleIds[label.id] == nil {
      if let bundle = await backend.savedBundleThreads(labelId: label.id),
        bundleIds[label.id] == nil
      {
        remember(bundle.threads)
        bundleIds[label.id] = bundle.threads.map(\.id)
        bundleNext[label.id] = bundle.nextPageToken
      }
    }
  }

  /// load a list's first page: the device's copy first, then Gmail's.
  ///
  /// for the inbox it also loads its bundles, its pinned threads in focus mode and the threads
  /// snoozes and todos name. A failure keeps the rows shown and says why under them.
  func load(_ view: MailView) async {
    guard !ended else { return }
    await showSaved(view)
    guard !ended else { return }
    loadingLists.insert(view)
    listErrors[view] = nil
    defer { loadingLists.remove(view) }
    do {
      switch view {
      case .snoozed:
        try await fetchMissing(Array(account.snoozes.keys))
      case .todos:
        try await fetchMissing(Array(account.emailTodos.keys))
      case .outbox:
        sending.refresh()
      case .inbox:
        // fetched bundles' threads come from their own lists, so the inbox's pages leave them out.
        for label in labels where label.bundle {
          try await loadBundle(label.id)
        }
        let query = inboxQuery
        let page = try await backend.inboxThreads(query: query, pageToken: nil)
        remember(page.threads)
        lists[view] = page.threads.map(\.id)
        nextPages[view] = page.nextPageToken
        inboxTokenQuery = query
        if focusOn { await loadFocus() }
        try await fetchMissing(Array(account.snoozes.keys) + Array(account.emailTodos.keys))
      default:
        let page = try await backend.threads(in: view, pageToken: nil)
        remember(page.threads)
        lists[view] = page.threads.map(\.id)
        nextPages[view] = page.nextPageToken
      }
    } catch {
      listErrors[view] = await errorText(error)
    }
  }

  // the query leaving the bundles whose own list came back out of the inbox's own list
  // (`Bundles.inboxExclusion`).
  private var inboxQuery: String {
    let known = labels.map { QueryLabel(id: $0.id, name: $0.name) }
    let bundled = Set(bundleLabelIds)
    return Bundles.inboxExclusion(
      known.filter { bundlesFetched.contains($0.id) && bundled.contains($0.id) }, known: known)
  }

  // a bundle's own inbox list: its first page (one paged past it keeps its later pages,
  // `Bundles.mergeFirstPage`), or with `more` its next page, whose failure the bundle's foot
  // shows. A first page's failure throws.
  private func loadBundle(_ labelId: String, more: Bool = false) async throws {
    let token = bundleNext[labelId]
    if more && (token == nil || bundlesLoading.contains(labelId)) { return }
    if more {
      bundlesLoading.insert(labelId)
      bundleErrors[labelId] = nil
    }
    defer { if more { bundlesLoading.remove(labelId) } }
    do {
      let page = try await backend.bundleThreads(
        labelId: labelId, pageToken: more ? token : nil,
        priority: list.state.bundle?.labelId == labelId ? .visible : .background)
      remember(page.threads)
      let loaded = bundleIds[labelId] ?? []
      let pageIds = page.threads.map(\.id)
      let merged =
        !more && bundlesPaged.contains(labelId) && page.nextPageToken != nil
        ? Bundles.mergeFirstPage(existing: loaded, page: pageIds) : nil
      if more {
        bundleIds[labelId] = loaded + pageIds.filter { !loaded.contains($0) }
        bundleNext[labelId] = page.nextPageToken
        bundlesPaged.insert(labelId)
      } else if let merged {
        bundleIds[labelId] = merged
      } else {
        bundleIds[labelId] = pageIds
        bundleNext[labelId] = page.nextPageToken
        bundlesPaged.remove(labelId)
      }
      bundlesFetched.insert(labelId)
    } catch {
      if more {
        bundleErrors[labelId] = await errorText(error)
      } else {
        throw error
      }
    }
  }

  /// fetch the next page of a bundle's inbox threads; a failure shows at the bundle's foot.
  func loadMoreBundle(_ labelId: String) {
    Task { try? await loadBundle(labelId, more: true) }
  }

  /// fetch the next page of each inbox bundle that needs one (`Bundles.bundlesToTopUp`): one
  /// with no thread left, or the open one short of a first page, with its end on screen
  /// (`endsShown`), or with few threads left past the one open.
  func topUpBundles(endsShown: Set<String>) {
    guard view == .inbox, !focusOn else { return }
    let state = list.state
    var supplies = state.rows.compactMap { row -> BundleSupply? in
      guard case .bundle(let header) = row else { return nil }
      let open = state.bundle?.labelId == header.labelId
      return BundleSupply(
        labelId: header.labelId, shown: header.threads.count, more: header.more,
        loading: header.loading, failed: bundleErrors[header.labelId] != nil, open: open,
        endShown: endsShown.contains(header.labelId),
        afterOpen: open ? state.openBundleTail?.after : nil)
    }
    // a bundle whose loaded threads all left shows no row.
    let listed = Set(supplies.map(\.labelId))
    for labelId in bundleLabelIds where !listed.contains(labelId) && bundleHasMore(labelId) {
      supplies.append(
        BundleSupply(
          labelId: labelId, shown: 0, more: true, loading: bundlesLoading.contains(labelId),
          failed: bundleErrors[labelId] != nil, open: false, endShown: false, afterOpen: nil))
    }
    for labelId in Bundles.bundlesToTopUp(supplies) { loadMoreBundle(labelId) }
  }

  /// whether Gmail has more of a bundle's inbox threads than were fetched.
  func bundleHasMore(_ labelId: String) -> Bool { bundleNext[labelId] != nil }

  // lists the inbox's pinned threads (`Focus.focusQuery`), which focus mode shows though they may
  // be past the inbox's pages loaded.
  private func loadFocus() async {
    if let page = try? await backend.threads(
      in: .search(Focus.focusQuery("in:inbox")), pageToken: nil)
    {
      remember(page.threads)
      focusIds = page.threads.map(\.id)
    }
  }

  /// turn focus mode on or off and remember it on the device.
  func setFocus(_ on: Bool) {
    focusOn = on
    UserDefaults.standard.set(on, forKey: Self.focusKey)
    if on { Task { await loadFocus() } }
  }

  /// load the shown list's next page, if it has one and the list isn't loading; a failure says
  /// why under its rows.
  func loadMore(_ target: MailView? = nil) async {
    let view = target ?? view
    guard let token = nextPages[view], !loadingLists.contains(view) else { return }
    loadingLists.insert(view)
    listErrors[view] = nil
    defer { loadingLists.remove(view) }
    do {
      let page: ThreadPage
      if case .search(let query) = view {
        guard query == searchQuery, let gmailQuery = searchGmailQuery else { return }
        page = try await backend.threads(in: .search(gmailQuery), pageToken: token)
        guard query == searchQuery else { return }
        remember(page.threads)
        searchThreadIds += page.threads.map(\.id).filter { !searchThreadIds.contains($0) }
        nextPages[view] = page.nextPageToken
        return
      } else if view == .inbox {
        let request = Bundles.inboxNextPage(
          inboxQuery, pageToken: token, tokenQuery: inboxTokenQuery)
        page = try await backend.inboxThreads(query: request.query, pageToken: request.pageToken)
        inboxTokenQuery = request.query
      } else {
        page = try await backend.threads(in: view, pageToken: token)
      }
      remember(page.threads)
      lists[view, default: []] += page.threads.map(\.id).filter {
        !(lists[view] ?? []).contains($0)
      }
      nextPages[view] = page.nextPageToken
    } catch {
      listErrors[view] = await errorText(error)
    }
  }

  /// try the shown list again after it failed: its next page when it has one, else all of it.
  func retryList(_ target: MailView? = nil) async {
    let view = target ?? view
    if nextPages[view] != nil {
      await loadMore(view)
    } else if case .search(let query) = view {
      await search(query)
    } else {
      await reload()
    }
  }

  private func fetchMissing(_ ids: [String]) async throws {
    let missing = Array(Set(ids.filter { threads[$0] == nil }))
    if !missing.isEmpty {
      remember(try await backend.summaries(ids: missing, priority: .background))
    }
  }

  // encrypted threads take their previews from the device, and those without one are
  // decrypted in the background.
  private func remember(_ summaries: [ThreadSummary]) {
    var unseen: [String] = []
    for fresh in summaries {
      var summary = queue.withQueued(fresh)
      if summary.encrypted {
        summary.preview = encryption.previews[summary.id]
        if summary.preview == nil { unseen.append(summary.id) }
      }
      threads[summary.id] = summary
    }
    encryption.wantPreviews(unseen)
  }

  /// check snoozed threads for newer mail; a call while one runs makes it run once more after.
  func checkWakeups() async {
    if wakeChecking {
      wakeCheckAgain = true
      return
    }
    wakeChecking = true
    defer { wakeChecking = false }
    repeat {
      wakeCheckAgain = false
      await checkWakeupsOnce()
    } while wakeCheckAgain
  }

  // watermarks of the snoozes the check watches: those still ahead or not long ended.
  private var wakeWatermarks: [String: String] {
    let nowMs = Date().epochMs
    return account.snoozes.compactMapValues { doc in
      guard let watermark = doc.snoozeWatermark,
        Wake.inLapseWindow(doc.snoozeDoc().snoozeUntil, now: nowMs)
      else { return nil }
      return watermark
    }
  }

  // reads a few pages of history per check; a longer scan goes on at the next check, and what it
  // found is used only once it reached the end.
  private func checkWakeupsOnce() async {
    let watermarks = wakeWatermarks
    guard let from = Wake.scanStart(watermarks, unfinishedStart: wakeScan?.start) else {
      wakeScan = nil
      woken = []
      skippedInbox = []
      return
    }
    var scan = (from.resume ? wakeScan : nil) ?? WakeScan(start: from.start)
    do {
      for _ in 0..<Self.historyPagesPerCheck {
        let page = try await backend.history(
          startHistoryId: scan.start, pageToken: scan.pageToken)
        scan.records += page.records
        scan.pageToken = page.nextPageToken
        if scan.pageToken == nil { break }
      }
      if scan.pageToken != nil {
        wakeScan = scan
        return
      }
      wakeScan = nil
      let newer = ThreadSnooze.newerMail(scan.records, watermarks: watermarks)
      let current = wakeWatermarks
      woken = Wake.stillFound(newer.inInbox, scanned: watermarks, current: current)
      skippedInbox = Wake.stillFound(newer.skippedInbox, scanned: watermarks, current: current)
    } catch {
      wakeScan = nil
    }
  }

  /// the label named by an id.
  func label(_ id: String) -> MailLabel? { labels.first { $0.id == id } }

  /// how far setting up the @hafa.cc address got, while the account has one.
  private var addressSetup: SetupState? {
    account.hafaAddress == nil ? nil : account.addressSetup
  }

  /// whether the @hafa.cc address is being set up and nothing is wrong.
  var addressWorking: Bool {
    AddressNotice.addressNoticeState(addressSetup, now: now.epochMs) == .working
  }

  /// why the @hafa.cc address isn't set up, while it needs the user; nil otherwise.
  var addressNotice: String? {
    AddressNotice.addressNoticeState(addressSetup, now: now.epochMs) == .error
      ? AddressNotice.noticeText(addressSetup, now: now.epochMs) : nil
  }

  /// counts the requests to scroll the list to its top, as tapping the shown view's tab makes.
  var topRequests = 0

  /// the shown list's title.
  var title: String { title(of: view) }

  /// a list's title.
  func title(of view: MailView) -> String {
    switch view {
    case .label(let id): label(id)?.name ?? "Label"
    case .search(let query): query
    default: view.fixedTitle ?? ""
    }
  }

  /// the user's labels, listed in the menu or not, in list order (`LabelNames.sortLabels`).
  var userLabels: [MailLabel] {
    LabelNames.sortLabels(labels.filter { !$0.isSystem }, name: \.name)
  }

  /// the labels listed in the menu, in list order (`LabelNames.sortLabels`).
  var menuLabels: [MailLabel] {
    LabelNames.sortLabels(labels.filter(\.sidebar), name: \.name)
  }

  /// the photo URL (without a size) for an address, or nil to draw initials.
  func photoUrl(for email: String) -> String? {
    contactPhotos[PlainAddress.addressKey(email)].flatMap { failedPhotos.contains($0) ? nil : $0 }
  }

  /// note that a contact photo failed to load.
  func photoFailed(_ url: String) {
    failedPhotos.insert(url)
  }

  // reads the contacts for their photos, at most every six hours, as Android syncs them.
  // Those kept on the device stand in until the first read, so suggestions work offline.
  private func readContacts() async {
    if let contactsReadAt, Date().timeIntervalSince(contactsReadAt) < 6 * 60 * 60 { return }
    if contacts.isEmpty {
      let saved = await backend.savedContacts()
      if contacts.isEmpty && !saved.isEmpty {
        contacts = saved
        contactPhotos = ContactPhotos.photoMap(saved)
      }
    }
    guard let contacts = try? await backend.allContacts() else { return }
    contactsReadAt = Date()
    self.contacts = contacts
    contactPhotos = ContactPhotos.photoMap(contacts)
    failedPhotos = []
  }

  /// threads in Drafts, those only the Outbox holds left out (`OutboxDrafts.draftThreadCount`).
  var draftCount: Int {
    OutboxDrafts.draftThreadCount(draftLabelThreads, outbox: sending.outboxDraftSet)
  }

  /// how many inbox rows carry each label, by label id: the counts More shows by its labels.
  var labelCounts: [String: Int] {
    var counts: [String: Int] = [:]
    for row in inboxRows {
      for labelId in row.thread.summary.labelIds { counts[labelId, default: 0] += 1 }
    }
    return counts
  }

  /// the user's labels as todos' tags name them (InboxCore's `TagIndex`).
  var labelTags: LabelTags<TagLabel> {
    TagIndex.labelTags(
      labels.map { TagLabel(id: $0.id, name: $0.name, type: $0.isSystem ? "system" : "user") })
  }

  /// the tone of the label each todo tag names, by the tag's key, for coloring tags.
  var labelTagTones: [String: String] {
    let byId = Dictionary(labels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return labelTags.compactMapValues { named in
      named.first.flatMap { byId[$0.id] }.map(LabelDisplay.tone)
    }
  }

  /// a thread's snooze as its row and screen show it now.
  func snoozeState(_ id: String) -> RowSnooze {
    RowSnooze.thread(account.snoozes[id], now: now, woken: woken.contains(id))
  }

  // the rows of `ids`, threads `groups` joins (see `joinedThreads(for:)`) once, under their
  // lead's id, where the first of them is listed.
  private func rows(
    _ ids: [String], sent: Bool = false, groups: [String: [String]] = [:]
  ) -> [ListModelRow<ListedThread>] {
    var seen: Set<String> = []
    return ids.compactMap { id -> ListModelRow<ListedThread>? in
      let group = groups[id] ?? [id]
      guard seen.insert(group[0]).inserted else { return nil }
      if group.count > 1 {
        return ListLayout.joinedRow(
          group, threads: threads, snoozes: account.snoozes, woken: woken, now: now, sent: sent)
      } else {
        return threads[id].flatMap { thread in
          ListLayout.rows(
            [thread], snoozes: account.snoozes, woken: woken, now: now, sent: sent
          ).first
        }
      }
    }
  }

  // whether a thread shows only in the Outbox: it has no message but drafts the Outbox holds.
  private func inOutboxOnly(_ thread: ThreadSummary) -> Bool {
    OutboxDrafts.onlyInOutbox(
      thread.id, sentOrReceived: thread.messageCount, outbox: sending.outboxDraftSet)
  }

  /// the labels whose inbox mail folds into a bundle.
  var bundleLabelIds: [String] { labels.filter(\.bundle).map(\.id) }

  /// the inbox's rows (`inboxIds`) less those still snoozed; threads joined into one row show
  /// once, under their lead's id.
  var inboxRows: [ListModelRow<ListedThread>] {
    rows(inboxIds, groups: inboxGroups).filter { row in
      row.status != .snoozed && row.thread.summary.inInbox && !inOutboxOnly(row.thread.summary)
    }
  }

  /// snoozed's rows: every thread still snoozed, joined ones as one row.
  var snoozedRows: [ListModelRow<ListedThread>] {
    rows(account.snoozes.keys.sorted(), groups: inboxGroups).filter { row in
      row.status == .snoozed && !inOutboxOnly(row.thread.summary)
    }
  }

  private func todos(_ filter: TodoFilter) -> [Todo] {
    placedTodos.filter { TodoRules.matchesFilter($0, filter, now: now.epochMs) }
  }

  /// the Todos view's headings: active todos of their own and those on active emails.
  var todosViewBuckets: [TodosViewBucket<ListModelRow<ListedThread>>] {
    let emails = shownEmailTodos.values.sorted { $0.id < $1.id }.compactMap {
      todo -> TodosViewEmail<ListModelRow<ListedThread>>? in
      rows([todo.threadId]).first.map { row in
        TodosViewEmail(
          email: row, todo: todo, inbox: row.thread.summary.inInbox,
          snoozed: row.status == .snoozed, pinned: row.thread.summary.isPinned,
          sortDate: row.sortDate)
      }
    }
    return TodosView.todosView(placedTodos, emails: emails, now: now.epochMs)
  }

  /// the inbox's sections with focus mode applied, and how many rows it hid.
  var focusedInbox: FocusResult<ListSectionModel<ListedThread>> {
    ListModel.focusInboxSections(inboxSections, openId: nil)
  }

  private var inboxSections: [ListSectionModel<ListedThread>] {
    let index = labelTags
    let emailTodos = shownEmailTodos
    return ListModel.inboxSections(
      inboxRows, now: now.epochMs, userLabelIds: bundleLabelIds, held: held,
      todos: account.settings.showTodos ? todos(.active) : [], exhausted: exhaustedBundles,
      todoLabels: { todo in TagIndex.todoLabelIds(todo.text, index: index) },
      rowTodoLabels: { row in
        ListModel.rowTodo(emailTodos, row).map { todo in
          TagIndex.todoLabelIds(todo.text, index: index)
        } ?? []
      })
  }

  // bundle labels Gmail is known to have no more of: their own list loaded, with no next page.
  private var exhaustedBundles: Set<String> {
    Set(
      bundleLabelIds.filter { labelId in
        bundleIds[labelId] != nil && bundleNext[labelId] == nil
          && !bundlesLoading.contains(labelId)
      })
  }

  // the places the inbox list holds now: its open bundle's and thread's, and the pinning of the
  // thread or todo the keyboard focused, each from when it was first held.
  private func heldNow() -> HeldPlaces {
    guard view == .inbox else { return .none }
    let state = list.state
    let labelId = state.bundle?.labelId
    let openId = state.open
    let focus = HeldPlaces.pinHeldFocus(state.focus, focusBy: state.focusBy)
    let focusedId = ListRowKey.threadId(focus).flatMap { id in id == openId ? nil : id }
    let todoKey = ListRowKey.todoId(focus).map(ListRowKey.todo)
    let missing =
      labelId.map { held.bundles[$0] == nil } ?? false
      || openId.map { held.threads[$0] == nil } ?? false
      || focusedId.map { held.pins[$0] == nil } ?? false
      || todoKey.map { held.pins[$0] == nil } ?? false
    let fresh =
      missing
      ? ListModel.openPlaces(
        inboxSections, openBundle: labelId, openId: openId, focusedId: focusedId,
        focusedTodo: ListRowKey.todoId(focus))
      : HeldPlaces.none
    func kept<Place>(_ key: String?, _ held: [String: Place], _ fresh: [String: Place])
      -> [String: Place]
    {
      if let key, let place = held[key] ?? fresh[key] { [key: place] } else { [:] }
    }
    return HeldPlaces(
      threads: kept(openId, held.threads, fresh.threads),
      bundles: kept(labelId, held.bundles, fresh.bundles),
      pins: kept(focusedId, held.pins, fresh.pins).merging(
        kept(todoKey, held.pins, fresh.pins)
      ) { first, _ in first })
  }

  // after each step of the shown list: a bundle or thread newly open holds its place, and one
  // closed lets go once its close has played.
  private func listStepped() {
    let next = held.holding(heldNow(), release: false)
    if next != held { held = next }
    let state = list.state
    let open = view == .inbox ? state.open : nil
    let bundle = view == .inbox ? state.bundle?.labelId : nil
    let letGo =
      held.bundles.keys.contains { $0 != bundle } || held.threads.keys.contains { $0 != open }
    guard letGo, heldRelease == nil else { return }
    heldRelease = Task { [weak self] in
      try? await Task.sleep(for: self?.heldReleaseDelay ?? .zero)
      guard let self else { return }
      self.heldRelease = nil
      let released = self.held.holding(self.heldNow(), release: true)
      if released != self.held { self.held = released }
    }
  }

  /// the search as it runs: its `#name`s naming labels as their `label:` terms.
  private var searchRun: String {
    SearchScopeRules.searchTagTerms(searchQuery, labels: labelTags)
  }

  /// the shown list laid out in sections.
  var sections: [MailSection] { sections(for: view) }

  /// a list's sections and the bundle paging its rows show.
  func supply(for view: MailView) -> ListSupply {
    ListSupply(
      sections: sections(for: view), bundlesWithMore: Set(bundleNext.keys),
      bundlesLoading: bundlesLoading)
  }

  /// a list laid out in sections.
  func sections(for view: MailView) -> [MailSection] {
    switch view {
    case .todos:
      ListLayout.sections(
        TodosView.limitTodosView(todosViewBuckets, limit: TodoPages.todoLimit(todoPages)), now: now)
    default:
      ListLayout.sections(
        sectionModels(for: view), labels: labels, emailTodos: shownEmailTodos, now: now)
    }
  }

  // a list's sections as the list model lays them out; none for Todos and the Outbox, which it
  // doesn't lay out.
  private func sectionModels(for view: MailView) -> [ListSectionModel<ListedThread>] {
    let nowMs = now.epochMs
    let showTodos = account.settings.showTodos
    return switch view {
    case .inbox:
      focusOn ? focusedInbox.sections : inboxSections
    case .snoozed:
      ListModel.snoozedSections(snoozedRows, now: nowMs, todos: showTodos ? todos(.snoozed) : [])
    case .todos, .outbox:
      []
    case .search:
      searchSections
    case .done:
      ListModel.plainSections(
        rows(lists[view] ?? [], groups: joinedThreads(for: view)), now: nowMs,
        todos: showTodos ? todos(.done) : [])
    case .drafts:
      ListModel.plainSections(
        rows(draftsListed, groups: joinedThreads(for: view)), now: nowMs)
    default:
      ListModel.plainSections(
        rows(lists[view] ?? [], sent: view == .sent, groups: joinedThreads(for: view)),
        now: nowMs)
    }
  }

  // the threads Gmail lists in Drafts that show there (`ThreadDrafts.draftsListShows`): not one
  // whose every draft is being sent, sent, scheduled or thrown away here, or held by the Outbox.
  private var draftsListed: [String] {
    let outbox = sending.outboxDraftSet.messageIds
    var byThread: [String: [LocalThreadDraft]] = [:]
    for local in sending.localDrafts {
      if let threadId = local.draftThreadId ?? local.threadId {
        byThread[threadId, default: []].append(local.draft)
      }
    }
    return (lists[.drafts] ?? []).filter { id in
      if let thread = threads[id] {
        ThreadDrafts.draftsListShows(
          thread.gmailMessages, local: byThread[id] ?? [], outbox: outbox)
      } else {
        true
      }
    }
  }

  // the search's threads its filter keeps (`ViewFilterRules`), and its todos among them
  // (`SearchScopeRules.searchTodos`).
  private var searchSections: [ListSectionModel<ListedThread>] {
    let run = searchRun
    let filter = ViewFilterRules.viewFilter(.search(query: run)) { value in
      self.labels.first { Search.labelQueryValue($0.name) == value.lowercased() }?.id
    }
    let kept = rows(searchThreadIds, groups: joinedThreads(for: .search(searchQuery))).filter {
      row in
      !inOutboxOnly(row.thread.summary)
        && ViewFilterRules.keepsThread(
          filter,
          FilteredThread(labelIds: row.thread.labelIds, snoozed: row.status == .snoozed))
    }
    let foundTodos =
      account.settings.showTodos
      ? SearchScopeRules.searchTodos(
        placedTodos, query: run, now: now.epochMs, labels: labelTags) : []
    return ListModel.plainSections(kept, now: now.epochMs, todos: foundTodos)
  }

  /// how many pages of todos the Todos view shows (`TodoPages`), counted afresh per view.
  private(set) var todoPages = 1

  /// how many todos the Todos view leaves out until more are asked for.
  var todosHidden: Int {
    max(0, TodosView.todosViewCount(todosViewBuckets) - TodoPages.todoLimit(todoPages))
  }

  /// show the Todos view's next page of todos.
  func showMoreTodos() {
    if todosHidden > 0 { todoPages += 1 }
  }

  /// how many threads the inbox shows, for the menu.
  var inboxCount: Int { inboxRows.count }

  /// how many threads and todos are snoozed now, for the menu.
  var snoozedCount: Int {
    snoozedRows.count + (account.settings.showTodos ? todos(.snoozed).count : 0)
  }

  /// how many todos of their own are still to do, for the menu, as Android's `activeTodos`.
  var activeTodoCount: Int { todos(.active).count }

  /// how many sends the Outbox holds that haven't gone, held ones on this device among them.
  var outboxCount: Int { sending.outboxItems.count }

  /// when the menu lists the Outbox (`SendSuggest.outboxShownAt`): now, a later moment, or nil
  /// while nothing is held up.
  var outboxShownAt: Int64? {
    SendSuggest.outboxShownAt(
      sending.outboxItems.map {
        OutboxTiming(status: $0.doc.status.rawValue, sendAt: $0.doc.sendAt)
      },
      now: now.epochMs)
  }

  /// this device's new messages in no Gmail thread yet (`OfflineDrafts.localOnlyDrafts`), newest
  /// first, which Drafts shows above its threads.
  var localOnlyDrafts: [LocalDraft] {
    let saved = OfflineDrafts.savedDraftMessages(
      (lists[.drafts] ?? []).compactMap { threads[$0] }.map { thread in
        (thread.id, thread.gmailMessages.map { ($0.id, $0.draft ? [SystemLabel.draft] : []) })
      })
    let local = sending.localDrafts
    let ids = Set(
      OfflineDrafts.localOnlyDrafts(
        OfflineDraftsInput(
          saved: saved,
          docs: account.outbox.map {
            OutboxDraftDoc(draftId: $0.draftId, status: $0.status.rawValue, threadId: $0.threadId)
          }, sending: sending.sendingDrafts,
          local: local.map {
            OfflineLocalDraft(
              localId: $0.draft.localId, threadId: $0.threadId, messageId: $0.draft.messageId,
              formerMessageIds: $0.draft.formerMessageIds, state: $0.draft.state)
          })))
    return local.filter { ids.contains($0.draft.localId) }.sorted {
      $0.draft.updatedAt > $1.draft.updatedAt
    }
  }

  /// what a thread's row says of its mail not sent yet: Not sent, Draft or Scheduled.
  ///
  /// `ThreadDrafts.rowDraftMark` reads it from Gmail's messages, this device's drafts and the
  /// Outbox. A joined row's (`threadsOf`) reads every one of its threads.
  func draftMark(_ thread: ThreadSummary) -> RowDraftMark? {
    let outbox = sending.outboxDraftSet
    let rowThreads = Set(threadsOf(thread.id))
    return ThreadDrafts.rowDraftMark(
      thread.gmailMessages,
      local: sending.localDrafts.filter {
        ($0.threadId ?? $0.draftThreadId).map(rowThreads.contains) == true
      }.map(\.draft),
      outbox: outbox.messageIds, scheduled: !outbox.sendThreadIds.isDisjoint(with: rowThreads),
      failed: !outbox.failedThreadIds.isDisjoint(with: rowThreads))
  }

  private func change(_ id: String, _ update: (inout ThreadSummary) -> Void) {
    if var thread = threads[id] {
      update(&thread)
      threads[id] = thread
    }
  }

  private func perform(_ work: @escaping @MainActor () async throws -> Void) {
    Task {
      do {
        try await work()
      } catch {
        sending.showNotice("That didn't go through. Try again.")
      }
    }
  }

  /// change a thread's labels: shown on its row at once and queued for Gmail.
  ///
  /// the change is sent in order and kept until Gmail takes it (`ChangeQueue`); `fromNotification`
  /// for Done or Snooze tapped on a notification. Returns the queue's keeping on the device, nil
  /// when nothing changed.
  @discardableResult
  func modify(_ id: String, add: [String], remove: [String], fromNotification: Bool = false)
    -> Task<Void, Never>?
  {
    guard
      let labeled = showLabeling(
        id, add: add, remove: remove, fromNotification: fromNotification)
    else { return nil }
    clearNotifications(for: [labeled])
    return queue.add([labeled])
  }

  /// change many threads' labels as ``modify(_:add:remove:fromNotification:)`` does, queued and
  /// kept together, as Android's `changeAll`; nil when nothing changed.
  @discardableResult
  func modifyAll(_ ids: [String], add: [String], remove: [String]) -> Task<Void, Never>? {
    let labeled = ids.compactMap { id in
      showLabeling(id, add: add, remove: remove, fromNotification: false)
    }
    guard !labeled.isEmpty else { return nil }
    clearNotifications(for: labeled)
    return queue.add(labeled)
  }

  // takes away the notifications of threads these changes read or take out of the inbox.
  private func clearNotifications(for changes: [NewLabelChange]) {
    let ids = changes.filter { labeled in
      labeled.remove.contains(SystemLabel.inbox) || labeled.remove.contains(SystemLabel.unread)
    }.map(\.threadId)
    if !ids.isEmpty { onClearNotifications?(ids) }
  }

  // shows a label change on the thread's row and returns it for the queue; nil when it changes
  // nothing.
  private func showLabeling(
    _ id: String, add: [String], remove: [String], fromNotification: Bool
  ) -> NewLabelChange? {
    let known = threads[id]?.labelIds
    let adding = known.map { labels in add.filter { !labels.contains($0) } } ?? add
    let removing = known.map { labels in remove.filter { labels.contains($0) } } ?? remove
    guard !adding.isEmpty || !removing.isEmpty else { return nil }
    change(id) { thread in
      thread.labelIds.formUnion(adding)
      thread.labelIds.subtract(removing)
    }
    return NewLabelChange(
      threadId: id, add: adding, remove: removing, fromNotification: fromNotification)
  }

  private func undoItems(_ ids: [String]) -> [UndoItem] {
    var seen: Set<String> = []
    return ids.filter { seen.insert($0).inserted }.map { id in
      UndoItem(
        id: id, labelIds: threads[id]?.labelIds.sorted() ?? [], snooze: account.snoozes[id])
    }
  }

  // offers to undo an action, unless it changed nothing undo could put back; a label change made
  // while another's undo is still on offer joins that undo.
  private func offerUndo(_ entry: UndoEntry) {
    if entry.items.isEmpty && entry.todos.isEmpty && entry.emailTodos.isEmpty { return }
    if entry.kind == .label, let previous = undo, previous.kind == .label {
      undo = UndoEntry(
        kind: .label, items: Undo.mergeUndoItems(previous.items, entry.items),
        todos: previous.todos
          + entry.todos.filter { todo in
            !previous.todos.contains { earlier in earlier.id == todo.id }
          },
        labels: Undo.undoLabels(.label, touched: (previous.labels ?? []) + (entry.labels ?? [])))
    } else {
      undo = entry
    }
  }

  /// take back the last action the undo bar offers: each thread's labels the action touched as
  /// they were (`Undo.undoChange`), its snooze where the action took it (`Undo.restoresSnooze`),
  /// its todos, and the learned times it counted.
  func undoLast() {
    guard let entry = undo else { return }
    for controller in [list, searchList] { controller.send(.undo) }
    undo = nil
    // what the action still had to do goes undone.
    if let sweep, sweep.joins == entry.id { sweep.task.cancel() }
    sweep = nil
    restore(entry)
  }

  // puts back what `entry`'s action changed: its threads' labels and snoozes, its todos, and the
  // learned times it counted.
  private func restore(_ entry: UndoEntry) {
    let restore = entry.labels ?? Undo.undoLabels(entry.kind, touched: [])
    for item in entry.items {
      let back = Undo.undoChange(
        before: item.labelIds, current: threads[item.id]?.labelIds.sorted() ?? [],
        restore: restore)
      if !back.add.isEmpty || !back.remove.isEmpty {
        modify(item.id, add: back.add, remove: back.remove)
      }
    }
    if Undo.restoresSnooze(entry.kind) {
      for item in entry.items where account.snoozes[item.id] != item.snooze {
        restoreSnooze(item.id, item.snooze)
      }
    }
    restoreTodos(entry.todos, dropping: entry.spawned)
    for todo in entry.emailTodos { saveEmailTodo(todo) }
    entry.extra?()
  }

  /// mark threads and todos done: the threads out of the inbox with their snoozes dropped, as
  /// one undo.
  func done(_ ids: [String], todos todoIds: [String] = []) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: todoIds, undoBefore: undoBefore) }
    endTodoEdits(todoIds)
    let items = undoItems(ids)
    for id in ids {
      modify(id, add: [], remove: [SystemLabel.inbox])
      if account.snoozes[id] != nil { setSnooze(id, until: nil) }
    }
    let before = todoIds.compactMap(todo).filter { !$0.done }
    let spawned = before.compactMap { completeTodo($0.id) }
    offerUndo(UndoEntry(kind: .done, items: items, todos: before, spawned: spawned))
    feel(.done)
  }

  /// mark a thread done.
  func done(_ id: String) { done([id]) }

  /// done on the thread a reply was sent in ("Send & done"), with no undo bar of its own.
  ///
  /// the send's undo puts it back through ``undoDoneWithSend(_:reopen:)``. Closes the thread if it
  /// is open. Nil when the thread isn't in the inbox or snoozed, so there is nothing to mark done.
  func doneWithSend(_ threadId: String) -> UndoEntry? {
    let key = rowKeyOf(threadId)
    guard let summary = rowSummary(key),
      ViewFilterRules.inboxAction(
        FilteredThread(labelIds: summary.labelIds.sorted(), snoozed: rowSnooze(key).isSnoozed))
        == .done
    else { return nil }
    let ids = threadsOf(key)
    let items = undoItems(ids)
    guard !items.isEmpty else { return nil }
    let undoBefore = undo?.id
    for id in ids {
      modify(id, add: [], remove: [SystemLabel.inbox])
      if account.snoozes[id] != nil { setSnooze(id, until: nil) }
    }
    heardAct(threads: [key], todos: [], undoBefore: undoBefore)
    if activeList.state.open == key { sendDoneRoute = SendDoneRoute(threadId: key, open: false) }
    return UndoEntry(kind: .done, items: items)
  }

  /// put back a thread ``doneWithSend(_:)`` marked done, as its send is undone or fails; with
  /// `reopen` (the user's undo), open it again when no thread is open.
  func undoDoneWithSend(_ entry: UndoEntry, reopen: Bool) {
    var seen: Set<String> = []
    let keys = entry.items.map { rowKeyOf($0.id) }.filter { seen.insert($0).inserted }
    for controller in [list, searchList] {
      controller.send(.restore(keys: keys.map(ListRowKey.thread)))
    }
    restore(entry)
    if reopen, activeList.state.open == nil, let first = keys.first {
      sendDoneRoute = SendDoneRoute(threadId: first, open: true)
    }
  }

  private func feel(_ kind: ActionFeedback.Kind) {
    actionFeedback = ActionFeedback(kind: kind, count: (actionFeedback?.count ?? 0) + 1)
  }

  /// done on `doneIds` and `todoIds` and Move to inbox on `inboxIds` as one action with one undo,
  /// named Done when it takes back anything done, as Android's `doneOrMoveToInbox`.
  func doneOrMoveToInbox(done doneIds: [String], inbox inboxIds: [String], todos todoIds: [String])
  {
    let undoBefore = undo?.id
    let archived = threadsOf(doneIds)
    let moved = threadsOf(inboxIds)
    defer { heardAct(threads: inboxIds + doneIds, todos: todoIds, undoBefore: undoBefore) }
    endTodoEdits(todoIds)
    let movedItems = undoItems(moved)
    let doneItems = undoItems(archived)
    for id in moved {
      modify(id, add: [SystemLabel.inbox], remove: [SystemLabel.spam, SystemLabel.trash])
    }
    for id in archived {
      modify(id, add: [], remove: [SystemLabel.inbox])
      if account.snoozes[id] != nil { setSnooze(id, until: nil) }
    }
    let before = todoIds.compactMap(todo).filter { !$0.done }
    let spawned = before.compactMap { completeTodo($0.id) }
    var seen: Set<String> = []
    let items = (movedItems + doneItems).filter { seen.insert($0.id).inserted }
    let kind: UndoKind = doneItems.isEmpty && before.isEmpty ? .notSpam : .done
    offerUndo(UndoEntry(kind: kind, items: items, todos: before, spawned: spawned))
    if kind == .done { feel(.done) }
  }

  /// done all on the section `key` of `view`: its unpinned threads and todos, bundles' too
  /// (`ListModel.doneAllIds`, `ListModel.doneAllTodos`), as one undo.
  func doneSection(_ key: String, in view: MailView) {
    guard let section = sectionModels(for: view).first(where: { $0.key == key }) else { return }
    done(ListModel.doneAllIds(section), todos: ListModel.doneAllTodos(section).map(\.id))
  }

  /// done all on a bundle: its todos and loaded threads but pinned ones; when Gmail has more of
  /// the label's inbox threads, every unpinned one it lists after (`Bundles.bundleSweepIds`), their
  /// undo joining the first.
  func doneBundle(_ labelId: String, threads shown: [String], todos todoIds: [String]) {
    let undoBefore = undo?.id
    let loaded = sweptIds(shown)
    done(loaded, todos: todoIds)
    sweepRest(labelId, acted: loaded, undoBefore: undoBefore) { [weak self] ids, _ in
      guard let self else { return }
      for id in ids {
        self.modify(id, add: [], remove: [SystemLabel.inbox])
        if self.account.snoozes[id] != nil { self.setSnooze(id, until: nil) }
      }
    } fresh: { items in
      UndoEntry(kind: .done, items: items)
    }
  }

  /// pin all on a bundle: its todos not pinned yet and every thread Done all would take, Gmail's
  /// other ones after, as one undo.
  func pinBundle(_ labelId: String, threads shown: [String], todos todoIds: [String]) {
    let undoBefore = undo?.id
    let loaded = sweptIds(shown)
    setPinned(loaded, true, todos: todoIds)
    sweepRest(labelId, acted: loaded, undoBefore: undoBefore) { [weak self] ids, _ in
      for id in ids { self?.modify(id, add: [SystemLabel.starred], remove: []) }
    } fresh: { items in
      UndoEntry(kind: .pin, items: items, pinned: true)
    }
  }

  /// unpin all on a bundle whose threads and todos are all pinned (`Bundles.bundleUnpinsAll`).
  func unpinBundle(threads shown: [String], todos todoIds: [String]) {
    setPinned(shown, false, todos: todoIds)
  }

  /// delete all on a bundle: its todos, and every thread Done all would take to the trash, Gmail's
  /// other ones after, as one undo.
  func deleteBundle(_ labelId: String, threads shown: [String], todos todoIds: [String]) {
    let undoBefore = undo?.id
    let loaded = sweptIds(shown)
    trash(loaded, todos: todoIds)
    sweepRest(labelId, acted: loaded, undoBefore: undoBefore) { [weak self] ids, _ in
      guard let self else { return }
      for id in ids {
        self.modify(id, add: [SystemLabel.trash], remove: [SystemLabel.inbox])
        if self.account.snoozes[id] != nil { self.setSnooze(id, until: nil) }
      }
    } fresh: { items in
      UndoEntry(kind: .trash, items: items)
    }
  }

  // a bundle's loaded rows as Done all takes them, pinned ones left: each of their threads.
  private func sweptIds(_ shown: [String]) -> [String] {
    threadsOf(
      Bundles.bundleSweepIds(
        shown: shown.map { SweptThread(id: $0, pinned: rowSummary($0)?.isPinned == true) },
        listed: [], pinned: []))
  }

  /// the bundle sweep running now, and the undo it joins (nil when it offers its own), as
  /// Android's `undoRest`.
  private(set) var sweep: (joins: UUID?, task: Task<Void, Never>)?

  // when Gmail has more of bundle `labelId`'s inbox threads than were fetched: lists the unpinned
  // ones (not read, so taken as carrying the bundle's labels) and runs `rest` on those not
  // `acted` on yet, with their history ids, as Android's `carryOutRest`. Their undo joins the one
  // the action offered (one other than `undoBefore`) while it is still on offer, and undoing it
  // stops the sweep; once another took its place, they go without one. When the action offered
  // none, `fresh` makes theirs. Offline, nothing more.
  private func sweepRest(
    _ labelId: String, acted: [String], undoBefore: UUID?,
    rest: @escaping @MainActor ([String], [String: String]) -> Void,
    fresh: @escaping @MainActor ([UndoItem]) -> UndoEntry
  ) {
    guard bundleHasMore(labelId) else { return }
    let offered = undo.map(\.id).flatMap { $0 == undoBefore ? nil : $0 }
    let inLabel = [SystemLabel.inbox, labelId]
    let task = Task {
      guard
        let pinned = try? await backend.threadStubs(
          labelIds: inLabel + [SystemLabel.starred], limit: Self.maxBulkThreads),
        let every = try? await backend.threadStubs(labelIds: inLabel, limit: Self.maxBulkThreads),
        !Task.isCancelled
      else { return }
      let done = Set(acted)
      let ids = Bundles.bundleSweepIds(
        shown: [], listed: every.map(\.id), pinned: pinned.map(\.id)
      ).filter { !done.contains($0) }
      guard !ids.isEmpty else { return }
      var watermarks: [String: String] = [:]
      for stub in every { watermarks[stub.id] = stub.historyId }
      // as they were, before `rest` changes them.
      let items = ids.map { id in
        UndoItem(
          id: id, labelIds: threads[id]?.labelIds.sorted() ?? inLabel.sorted(),
          snooze: account.snoozes[id])
      }
      let joins = offered != nil && undo?.id == offered
      rest(ids, watermarks)
      if offered == nil {
        offerUndo(fresh(items))
      } else if joins {
        undo?.items += items
      }
    }
    sweep = (offered, task)
  }

  // the most threads a bundle's sweep lists from Gmail.
  private static let maxBulkThreads = 500

  /// put threads back in the inbox, with an undo.
  func moveToInbox(_ ids: [String]) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: [], undoBefore: undoBefore) }
    let items = undoItems(ids)
    for id in ids {
      modify(id, add: [SystemLabel.inbox], remove: [SystemLabel.spam, SystemLabel.trash])
    }
    offerUndo(UndoEntry(kind: .notSpam, items: items))
  }

  /// put a thread back in the inbox.
  func moveToInbox(_ id: String) { moveToInbox([id]) }

  // writes a snooze until a local wall time, or clears it; the watermark is the thread's history
  // id now, so only mail newer than this snooze wakes it.
  private func setSnooze(_ id: String, until: String?, watermark known: String? = nil) {
    let watermark = known ?? threads[id]?.historyId
    if let until {
      onClearNotifications?([id])
      account.snoozes[id] = ThreadSnoozeDoc(snoozeUntil: until, snoozeWatermark: watermark)
    } else {
      account.snoozes[id] = nil
    }
    woken.remove(id)
    skippedInbox.remove(id)
    perform { [backend] in
      try await backend.setSnooze(threadId: id, until: until, watermark: watermark)
    }
  }

  private func restoreSnooze(_ id: String, _ doc: ThreadSnoozeDoc?) {
    account.snoozes[id] = doc
    perform { [backend] in
      try await backend.setSnooze(
        threadId: id, until: doc?.snoozeUntil, watermark: doc?.snoozeWatermark)
    }
    Task { await checkWakeups() }
  }

  private func stats(_ kind: StatsKind) -> SnoozeDevicePartition {
    switch kind {
    case .snooze: account.snoozeStats
    case .send: account.sendStats
    }
  }

  private func setStats(_ kind: StatsKind, _ partition: SnoozeDevicePartition) {
    switch kind {
    case .snooze: account.snoozeStats = partition
    case .send: account.sendStats = partition
    }
  }

  // counts a pick in the learned times, as Android's `SnoozeStatsStore.commit`; returns what
  // takes it back.
  private func learn(_ kind: StatsKind, _ choice: TimeChoice) -> @MainActor () -> Void {
    let before = stats(kind)
    let result = SnoozeSuggest.commit(
      before, Date().epochMs, choice.learnAt.epochMs, choice.source, choice.keyId)
    let deltas = SnoozeStatsWire.voteDeltas(before, result.next)
    let custom = choice.source == .custom
    setStats(kind, result.next)
    let change = StatsChange(
      deltas: deltas, next: result.next, writesLastCustom: custom,
      lastCustom: result.next.lastCustom)
    perform { [backend] in try await backend.saveStats(kind, change) }
    return { [weak self] in
      guard let self else { return }
      let reverted = SnoozeSuggest.undoCommit(self.stats(kind), result.undoSnapshot)
      self.setStats(kind, reverted)
      let undoChange = StatsChange(
        deltas: SnoozeStatsWire.negated(deltas), next: reverted, writesLastCustom: custom,
        lastCustom: result.undoSnapshot.prevLastCustom)
      self.perform { [backend = self.backend] in try await backend.saveStats(kind, undoChange) }
    }
  }

  /// the snooze sheet's rows now.
  var snoozeChoices: [TimeChoice] { snoozeChoices(now: Date()) }

  /// the snooze sheet's rows at `now`.
  func snoozeChoices(now: Date) -> [TimeChoice] {
    TimeChoices.snooze(stats: account.snoozeStats, now: now)
  }

  /// the schedule sheet's rows at `now`, varied with `seed`.
  func sendChoices(seed: Int64, now: Date) -> [TimeChoice] {
    TimeChoices.send(stats: account.sendStats, settings: account.settings, now: now, seed: seed)
  }

  /// snooze threads, todos or a bundle's threads and todos to a picked time, with one undo.
  ///
  /// a thread snoozed from outside the inbox goes back in. False, doing nothing, once the time has
  /// passed.
  @discardableResult
  func snooze(_ target: SnoozeTarget, to choice: TimeChoice) -> Bool {
    guard choice.date > Date() else { return false }
    var threadIds: [String] = []
    var todoIds: [String] = []
    var bundleSwept: String?
    switch target {
    case .thread(let id, _): threadIds = [id]
    case .todo(let id, _): todoIds = [id]
    case .rows(let threads, let todos, _):
      threadIds = threads
      todoIds = todos
    case .bundle(let labelId, let threads, let todos, _):
      threadIds = sweptIds(threads)
      todoIds = todos
      bundleSwept = labelId
    }
    let undoBefore = undo?.id
    let rowIds = threadIds
    if bundleSwept == nil { threadIds = threadsOf(threadIds) }
    defer { heardAct(threads: rowIds, todos: todoIds, undoBefore: undoBefore) }
    let items = undoItems(threadIds)
    endTodoEdits(todoIds)
    let beforeTodos = todoIds.compactMap(todo)
    let until = LocalTime.toIso(choice.date.epochMs)
    for id in threadIds {
      modify(id, add: [SystemLabel.inbox], remove: [])
      setSnooze(id, until: until)
    }
    for todo in beforeTodos {
      saveTodo(TodoRules.withSnoozed(todo, until: choice.date.epochMs, now: Date().epochMs))
    }
    let unlearn = learn(.snooze, choice)
    offerUndo(UndoEntry(kind: .snooze, items: items, todos: beforeTodos, extra: unlearn))
    feel(.snooze)
    if let bundleSwept {
      sweepRest(bundleSwept, acted: threadIds, undoBefore: undoBefore) {
        [weak self] ids, watermarks in
        for id in ids {
          self?.modify(id, add: [SystemLabel.inbox], remove: [])
          self?.setSnooze(id, until: until, watermark: watermarks[id])
        }
      } fresh: { items in
        UndoEntry(kind: .snooze, items: items, extra: unlearn)
      }
    }
    return true
  }

  /// wake snoozed threads now.
  func wake(_ ids: [String]) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: [], undoBefore: undoBefore) }
    for id in ids where account.snoozes[id] != nil { setSnooze(id, until: nil) }
  }

  /// wake a snoozed thread now.
  func wake(_ id: String) { wake([id]) }

  /// pin or unpin threads and todos, as one undo.
  func setPinned(_ ids: [String], _ pinned: Bool, todos todoIds: [String] = []) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: todoIds, undoBefore: undoBefore) }
    endTodoEdits(todoIds)
    let items = undoItems(ids)
    for id in ids {
      if pinned {
        modify(id, add: [SystemLabel.starred], remove: [])
      } else {
        modify(id, add: [], remove: [SystemLabel.starred])
      }
    }
    let before = todoIds.compactMap(todo).filter { $0.pinned != pinned }
    for todo in before { saveTodo(TodoRules.withPinToggled(todo, now: Date().epochMs)) }
    offerUndo(UndoEntry(kind: .pin, items: items, todos: before, pinned: pinned))
  }

  /// pin or unpin a thread.
  func togglePin(_ id: String) {
    guard let thread = rowSummary(id) else { return }
    setPinned([id], !thread.isPinned)
  }

  /// mark a thread important or not, as Android's marker beside the subject does, with no undo.
  func setImportant(_ id: String, _ important: Bool) {
    for id in threadsOf(id) {
      if important {
        modify(id, add: [SystemLabel.important], remove: [])
      } else {
        modify(id, add: [], remove: [SystemLabel.important])
      }
    }
  }

  /// how many conversations a filter's Gmail search matches, as the filter editor says it: a
  /// count, with `+` past a page of 100; nil when Gmail can't say.
  func filterMatchCount(_ query: String) async -> String? {
    if query.trimmingCharacters(in: .whitespaces).isEmpty {
      "0"
    } else if let found = try? await backend.threadIds(matching: query, limit: 100) {
      found.more ? "\(found.ids.count)+" : "\(found.ids.count)"
    } else {
      nil
    }
  }

  /// mark a thread read, as opening it does, with no undo.
  func markRead(_ id: String) {
    for id in threadsOf(id) where threads[id]?.unread == true {
      modify(id, add: [], remove: [SystemLabel.unread])
    }
  }

  /// mark threads read or unread, with an undo.
  func setUnread(_ ids: [String], _ unread: Bool) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: [], undoBefore: undoBefore) }
    let items = undoItems(ids)
    for id in ids {
      if unread {
        modify(id, add: [SystemLabel.unread], remove: [])
      } else {
        modify(id, add: [], remove: [SystemLabel.unread])
      }
    }
    offerUndo(UndoEntry(kind: unread ? .unread : .read, items: items))
  }

  /// mark a thread unread.
  func markUnread(_ id: String) { setUnread([id], true) }

  /// report threads as spam, or take them out of spam, with an undo.
  func setSpam(_ ids: [String], _ spam: Bool) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: [], undoBefore: undoBefore) }
    let items = undoItems(ids)
    for id in ids {
      if spam {
        modify(id, add: [SystemLabel.spam], remove: [SystemLabel.inbox])
        if account.snoozes[id] != nil { setSnooze(id, until: nil) }
      } else {
        modify(id, add: [SystemLabel.inbox], remove: [SystemLabel.spam])
      }
    }
    offerUndo(UndoEntry(kind: spam ? .spam : .notSpam, items: items))
  }

  /// report a thread as spam, with an undo.
  func reportSpam(_ id: String) { setSpam([id], true) }

  /// move threads to the trash, dropping their snoozes, and delete todos, as one undo.
  func trash(_ ids: [String], todos todoIds: [String] = []) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: todoIds, undoBefore: undoBefore) }
    endTodoEdits(todoIds)
    let items = undoItems(ids)
    for id in ids {
      modify(id, add: [SystemLabel.trash], remove: [SystemLabel.inbox])
      if account.snoozes[id] != nil { setSnooze(id, until: nil) }
    }
    let before = todoIds.compactMap(todo)
    for todo in before { saveTodo(TodoRules.withDeleted(todo, now: Date().epochMs)) }
    offerUndo(UndoEntry(kind: items.isEmpty ? .delete : .trash, items: items, todos: before))
  }

  /// move a thread to the trash.
  func trash(_ id: String) { trash([id]) }

  /// add and remove labels on threads, as a label change undo (joined with one still on offer).
  func relabel(_ ids: [String], add: [String], remove: [String]) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: [], undoBefore: undoBefore) }
    let items = undoItems(ids)
    for id in ids { modify(id, add: add, remove: remove) }
    offerUndo(
      UndoEntry(
        kind: .label, items: items, labels: Undo.undoLabels(.label, touched: add + remove)))
  }

  /// move threads into one of Gmail's categories (`Categories.categoryChange`), as one undo.
  func changeCategory(_ ids: [String], to category: String) {
    let undoBefore = undo?.id
    let rowIds = ids
    let ids = threadsOf(ids)
    defer { heardAct(threads: rowIds, todos: [], undoBefore: undoBefore) }
    let moves = ids.compactMap { id -> (String, LabelDelta)? in
      guard let thread = threads[id] else { return nil }
      let delta = Categories.categoryChange(thread.labelIds.sorted(), chosen: category)
      return delta.add.isEmpty && delta.remove.isEmpty ? nil : (id, delta)
    }
    if moves.isEmpty { return }
    let items = undoItems(moves.map(\.0))
    for (id, delta) in moves { modify(id, add: delta.add, remove: delta.remove) }
    offerUndo(
      UndoEntry(
        kind: .move, items: items,
        labels: Undo.undoLabels(.move, touched: moves.flatMap { $0.1.add + $0.1.remove })))
  }

  /// store a todo as it now is, here at once and then in Firestore; a deleted one goes.
  func saveTodo(_ todo: Todo) {
    showTodo(todo)
    perform { [backend] in try await backend.saveTodo(todo) }
  }

  /// show a todo as it now is here, before Firestore has it; a deleted one goes.
  func showTodo(_ todo: Todo) {
    if todo.deleted {
      account.todos.removeAll { $0.id == todo.id }
    } else if let index = account.todos.firstIndex(where: { $0.id == todo.id }) {
      account.todos[index] = todo
    } else {
      account.todos.append(todo)
    }
  }

  // puts todos back as they were before an action, keeping text typed since, and deletes the
  // copies the action made of repeating ones.
  private func restoreTodos(_ before: [Todo], dropping spawned: [Todo]) {
    let nowMs = Date().epochMs
    for todo in before {
      saveTodo(TodoTyping.undoneTodo(todo, current: self.todo(todo.id), now: nowMs))
    }
    for copy in spawned {
      saveTodo(TodoRules.withDeleted(self.todo(copy.id) ?? copy, now: nowMs))
    }
  }

  /// a new todo's id.
  static func newTodoId() -> String {
    UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
  }

  /// the todo of its own with an id, as shown; a new one not saved yet has nothing to act on.
  func todo(_ id: String) -> Todo? {
    if let stored = account.todos.first(where: { $0.id == id }) {
      todoTyping[id].map { TodoRules.withText(stored, text: $0, now: Date().epochMs) } ?? stored
    } else {
      nil
    }
  }

  /// the todo on a thread's email, as shown.
  func emailTodo(_ threadId: String) -> EmailTodo? { shownEmailTodos[threadId] }

  /// store an email's todo as it now is, here at once and then in Firestore.
  func saveEmailTodo(_ todo: EmailTodo) {
    account.emailTodos[todo.threadId] = todo.deleted ? nil : todo
    perform { [backend] in try await backend.saveEmailTodo(todo) }
  }

  /// delete the todo on a thread's email, with an undo; the email stays as it is.
  func deleteEmailTodo(_ threadId: String) {
    guard let before = account.emailTodos[threadId] else { return }
    let undoBefore = undo?.id
    defer { heardAct(threads: [threadId], todos: [], undoBefore: undoBefore) }
    cancelTodoTyping(before.id)
    saveEmailTodo(LinkedTodos.withEmailTodoDeleted(before, now: Date().epochMs))
    offerUndo(UndoEntry(kind: .delete, emailTodos: [before]))
  }

  /// end the edit of the todo being edited, when it is one of `ids`, saving its text, as an
  /// action on it does first.
  func endTodoEdits(_ ids: [String]) {
    if let editing = editingTodoId, ids.contains(editing) { setEditingTodo(nil) }
  }

  // drops a todo's typing not saved yet.
  private func cancelTodoTyping(_ id: String) {
    todoSaveTimers[id]?.cancel()
    todoSaveTimers[id] = nil
    todoTyping[id] = nil
  }

  // marks a todo done, saving the copy a repeating one makes; returns that copy.
  private func completeTodo(_ id: String) -> Todo? {
    guard let todo = todo(id) else { return nil }
    let completion = TodoRules.withDone(todo, now: Date().epochMs, newId: Self.newTodoId())
    saveTodo(completion.done)
    if let spawned = completion.spawned { saveTodo(spawned) }
    return completion.spawned
  }

  /// check a todo off, with an undo, or put it back.
  func setTodoDone(_ id: String, _ done: Bool) {
    endTodoEdits([id])
    guard let before = todo(id) else { return }
    if done {
      self.done([], todos: [id])
    } else {
      saveTodo(TodoRules.withReactivated(before, now: Date().epochMs))
    }
  }

  /// wake a snoozed todo now, or make a done one active again.
  func wakeTodo(_ id: String) {
    endTodoEdits([id])
    guard let todo = todo(id) else { return }
    saveTodo(TodoRules.withReactivated(todo, now: Date().epochMs))
  }

  /// give a todo the repeat rule `draft`, from the snooze sheet.
  func setTodoRepeat(_ id: String, _ draft: TodoRepeatDraft) {
    endTodoEdits([id])
    guard let todo = todo(id) else { return }
    saveTodo(TodoRules.withRepeat(todo, draft: draft, now: Date().epochMs))
  }

  /// pin or unpin a todo, with an undo.
  func toggleTodoPin(_ id: String) {
    guard let todo = todo(id) else { return }
    setPinned([], !todo.pinned, todos: [id])
  }

  /// delete a todo, with an undo.
  func deleteTodo(_ id: String) { trash([], todos: [id]) }

  /// the address mail goes from unless a draft names its own.
  var defaultSender: Person { sending.defaultFrom }

  /// hand a message to the Outbox to send at a picked time, and count the pick; `done` marks a
  /// reply's thread done.
  func schedule(
    _ request: ComposeRequest, draft: Draft, edited: Bool, unencrypted: Bool, at choice: TimeChoice,
    done: Bool = false
  ) {
    _ = learn(.send, choice)
    sending.send(
      request, draft: draft, edited: edited, unencrypted: unencrypted, sendAt: choice.date.epochMs,
      chosenAt: choice.chosenAt?.epochMs, undoable: false, done: done)
  }

  /// the addresses that are the user's own.
  var ownAddresses: [String] {
    var seen: Set<String> = []
    let all =
      [email] + sending.senders.map(\.email) + [account.settings.sendAsDefault].compactMap { $0 }
    return all.filter { seen.insert(PlainAddress.addressKey($0)).inserted }
  }

  /// the draft answering `message` in `threadId` starts as.
  func answer(_ kind: ComposeKind, to message: MailMessage, threadId: String) -> Draft {
    ComposeStart.draft(
      kind, to: message, threadId: threadId, ownAddresses: ownAddresses,
      senders: sending.senders, defaultFrom: defaultSender, signature: signature)
  }

  /// the signature new messages carry, nil for none.
  var signature: String? {
    guard let signature = account.settings.signature,
      !signature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return signature
  }

  // the address a message about `message` goes from: the own address it reached.
  private func sender(for message: MailMessage) -> Person {
    let email = Compose.replyFromAddress(
      message.participants, ownAddresses: ownAddresses, fallback: defaultSender.email)
    return Person(
      SenderList.sender(
        for: email, in: sending.senders.map(\.mailbox),
        fallback: Person(name: "", email: email).mailbox))
  }

  /// run a search (the whole query, chips included) and remember it.
  ///
  /// Gmail is asked for the mail `SearchScopeRules.searchScope` names (none for `is:todo`, or
  /// `is:snoozed` alone, which come from the device); when it can't be reached, the mail loaded
  /// on the device is searched instead (`OfflineSearch`). Emails whose todo matches join them.
  func search(_ query: String) async {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return }
    rememberSearch(trimmed)
    searchGeneration += 1
    let generation = searchGeneration
    // a search still looking inside encrypted mail is stale now.
    searchingEncrypted = false
    if trimmed != searchQuery {
      // a new search starts with no rows, as Android's new search view does.
      searchThreadIds = []
      searchList.send(.reset)
    }
    searchQuery = trimmed
    searchGmailQuery = nil
    for key in nextPages.keys where key.isSearch { nextPages[key] = nil }
    for key in listErrors.keys where key.isSearch { listErrors[key] = nil }
    searchedOffline = false
    searchList.send(.clearSelection)
    let run = searchRun
    let scope = SearchScopeRules.searchScope(run)
    searching = true
    defer { if generation == searchGeneration { searching = false } }
    var ids: [String] = []
    var offline = false
    if let gmailQuery = scope.gmailQuery {
      do {
        let page = try await backend.threads(in: .search(gmailQuery), pageToken: nil)
        remember(page.threads)
        ids = page.threads.map(\.id)
        if generation == searchGeneration {
          searchGmailQuery = gmailQuery
          nextPages[.search(trimmed)] = page.nextPageToken
        }
      } catch {
        ids = await offlineMatches(gmailQuery)
        offline = true
      }
    } else if scope.snoozedOnly {
      ids = account.snoozes.keys.sorted()
    }
    if account.settings.showTodos {
      let tagged = SearchScopeRules.searchEmailTodos(
        Array(account.emailTodos.values), query: run, labels: labelTags)
      try? await fetchMissing(tagged)
      ids += tagged.filter { !ids.contains($0) }
    }
    guard generation == searchGeneration else { return }
    searchThreadIds = ids
    searchedOffline = offline
    if !offline, scope.gmailQuery != nil { await searchEncrypted(run, generation: generation) }
  }

  // counts searches run, so only the newest one's answer and flags show.
  @ObservationIgnored private var searchGeneration = 0

  // gmail's search can't see inside encrypted mail: fetch it a page at a time, decrypt it on the
  // device and add the threads that match, as Android's `searchEncrypted`.
  private func searchEncrypted(_ run: String, generation: Int) async {
    let parsed = Search.parseQuery(run, cursor: nil)
    guard encryption.status == .unlocked, let gmailQuery = Pgp.encryptedSearchQuery(parsed)
    else { return }
    searchingEncrypted = true
    defer { if generation == searchGeneration { searchingEncrypted = false } }
    try? await encryption.searchEncrypted(parsed, gmailQuery: gmailQuery) { matches in
      guard generation == searchGeneration else { return }
      try? await fetchMissing(matches)
      guard generation == searchGeneration else { return }
      let merged = searchThreadIds + matches.filter { !searchThreadIds.contains($0) }
      searchThreadIds = merged.sorted {
        (threads[$0]?.lastDate ?? .distantPast) > (threads[$1]?.lastDate ?? .distantPast)
      }
    }
  }

  // the threads on the device a Gmail query matches, newest first, as the device can tell: the
  // saved copy's with their bodies' text, and those loaded this session.
  private func offlineMatches(_ gmailQuery: String) async -> [String] {
    let parsed = Search.parseQuery(gmailQuery, cursor: nil)
    let terms = OfflineSearch.freeTerms(parsed.free)
    let named = labels.map { NamedLabel(id: $0.id, name: $0.name) }
    let decrypted = encryption.searchCached(parsed)
    var held: [String: SavedSearchThread] = [:]
    for summary in threads.values { held[summary.id] = SavedSearchThread(summary: summary) }
    for saved in await backend.savedSearchThreads() {
      held[saved.summary.id] = SavedSearchThread(
        summary: threads[saved.summary.id] ?? saved.summary, saved: saved.saved)
    }
    let found = held.values.filter { thread in
      let summary = thread.summary
      return decrypted.contains(summary.id)
        || OfflineSearch.matchesOffline(
          OfflineThread(
            subject: summary.subject, snippet: summary.snippet,
            senders: summary.senders.map { SearchPerson(name: $0.name, email: $0.email) },
            labelIds: summary.labelIds.sorted(), unread: summary.unread, saved: thread.saved),
          chips: parsed.chips, terms: terms, labels: named)
    }
    remember(found.map(\.summary).filter { threads[$0.id] == nil })
    return found.map(\.summary).sorted { $0.lastDate > $1.lastDate }.map(\.id)
  }

  /// put a search first among the recent ones.
  func rememberSearch(_ query: String) {
    recentSearches = RecentSearches.addRecentSearch(recentSearches, query: query)
    UserDefaults.standard.set(recentSearches, forKey: Self.recentSearchesKey)
  }

  /// forget a recent search.
  func forgetSearch(_ query: String) {
    recentSearches = RecentSearches.removeRecentSearch(recentSearches, query: query)
    UserDefaults.standard.set(recentSearches, forKey: Self.recentSearchesKey)
  }

  /// up to six contacts for what's typed in a recipient field, best first, leaving out the
  /// addresses already chosen (`ContactMatch.suggestContacts`).
  func suggestedContacts(_ typed: String, excluding chosen: [String]) -> [Person] {
    ContactMatch.suggestContacts(contacts, query: typed, exclude: chosen).map(Person.init)
  }

  /// people search completes `from:` and the like with, best first, as Android's: saved
  /// contacts, then other contacts, then the senders of loaded mail, newest first.
  var searchContacts: [Mailbox] {
    let saved = contacts.enumerated().sorted { left, right in
      left.element.other == right.element.other
        ? left.offset < right.offset : !left.element.other
    }
    .flatMap { entry in entry.element.emails.map { Mailbox(name: entry.element.name, email: $0) } }
    let recent = threads.values.sorted { $0.lastDate > $1.lastDate }.flatMap(\.senders)
      .map(\.mailbox)
    var seen: Set<String> = [email.lowercased()]
    return (saved + recent).filter {
      !$0.email.isEmpty && seen.insert($0.email.lowercased()).inserted
    }
  }

  /// change the synced settings.
  func updateSettings(_ update: (inout AccountSettings) -> Void) {
    update(&account.settings)
    let settings = account.settings
    perform { [backend] in try await backend.saveSettings(settings) }
  }

  /// whether a message's remote images show without asking: the setting says always, or its
  /// sender is one whose images always show.
  func showsImages(from sender: Person) -> Bool {
    account.settings.images == .always
      || account.settings.imageSenders.contains(PlainAddress.addressKey(sender.email))
  }

  /// always show images from a sender, or stop.
  func setImageSender(_ sender: Person, always: Bool) {
    let key = PlainAddress.addressKey(sender.email)
    guard !key.isEmpty else { return }
    if always {
      account.settings.imageSenders.insert(key)
    } else {
      account.settings.imageSenders.remove(key)
    }
    perform { [backend] in try await backend.setImageSender(key, always: always) }
  }

  /// where unsubscribing from a message stands.
  func unsubscribeStep(_ messageId: String) -> UnsubscribeStep {
    unsubscribeSteps[messageId] ?? .idle
  }

  /// unsubscribe from a message's list the way its headers say (`Unsubscribe.parseUnsubscribe`):
  /// one-click through the server, mail through the send path, a page through `openPage`, which
  /// leaves the step as it was.
  func unsubscribe(_ message: MailMessage, openPage: (URL) -> Void) {
    let before = unsubscribeStep(message.id)
    guard before != .working, let options = message.unsubscribe else { return }
    switch options.preferred {
    case .oneClick:
      guard let url = options.oneClickUrl else { return }
      unsubscribeSteps[message.id] = .working
      Task {
        let result = await backend.unsubscribeOneClick(
          messageId: message.id, url: url,
          post: message.listUnsubscribePost ?? Unsubscribe.oneClickBody)
        unsubscribeSteps[message.id] =
          switch result {
          case .unsubscribed: .unsubscribed
          case .failed: .failed
          case .signIn: .signIn
          case .offline: .offline
          }
      }
    case .mailto:
      guard let mail = options.mailto else { return }
      unsubscribeSteps[message.id] = .working
      let subject = mail.subject.trimmingCharacters(in: .whitespacesAndNewlines)
      let body = mail.body.trimmingCharacters(in: .whitespacesAndNewlines)
      let draft = Draft(
        from: sender(for: message), to: [Person(name: "", email: mail.address)],
        subject: subject.isEmpty ? "Unsubscribe" : subject,
        body: body.isEmpty ? "Please unsubscribe me from this list." : body)
      Task {
        do {
          try sending.sendNow(draft)
          unsubscribeSteps[message.id] = .requested
        } catch {
          unsubscribeSteps[message.id] = .failed
        }
      }
    case .url:
      if let page = options.url.flatMap(URL.init(string:)) { openPage(page) }
    case nil:
      unsubscribeSteps[message.id] = .failed
    }
  }

  /// the `cid:` images of a message whose data Gmail holds apart, fetched, by part id.
  func inlineImages(_ message: MailMessage) async -> [String: String] {
    var fetched: [String: String] = [:]
    for part in message.body.inline where part.data == nil {
      guard let attachmentId = part.attachmentId,
        let data = try? await backend.attachment(messageId: message.id, attachmentId: attachmentId)
      else { continue }
      fetched[part.partId] = data
    }
    return fetched
  }

  /// the invite a message carries, with what the user's calendar says about it; nil when it has
  /// none, as Android's `Invites.load`.
  func invite(in message: MailMessage) async -> InviteCard? {
    guard let part = message.body.calendar else { return nil }
    var data = part.data
    if data == nil, let attachmentId = part.attachmentId {
      data = try? await backend.attachment(messageId: message.id, attachmentId: attachmentId)
    }
    guard let data,
      let invite = ICalendar.parseCalendar(Mime.decodeBase64UrlText(data, charset: part.charset)),
      let event = ICalendar.primaryEvent(invite)
    else { return nil }
    let attendee = ICalendar.findAttendee(event, ownAddresses: ownAddresses)
    let calendarEvent = try? await backend.calendarEvent(
      iCalUID: event.uid, occurrenceStart: event.recurrenceId?.epochStart())
    var conflicts: [String] = []
    if case .dateTime = event.start, case .dateTime = event.end, invite.method != "CANCEL",
      let start = event.start.epochStart(), let end = event.end.epochStart()
    {
      conflicts =
        ((try? await backend.overlapping(start: start, end: end, exceptICalUID: event.uid))
        ?? []).map { busy in
          let title = busy.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
          return title.isEmpty ? "Busy" : title
        }
    }
    let answered = ["ACCEPTED", "TENTATIVE", "DECLINED"]
    let fromCalendar: String? =
      switch calendarEvent?.selfResponse {
      case "accepted": "ACCEPTED"
      case "tentative": "TENTATIVE"
      case "declined": "DECLINED"
      default: nil
      }
    return InviteCard(
      invite: invite, event: event, selfPerson: attendee?.person,
      answer: fromCalendar
        ?? attendee.flatMap { answered.contains($0.partstat) ? $0.partstat : nil },
      calendarEvent: calendarEvent, conflicts: conflicts)
  }

  /// answer an invite and return the card as it now stands.
  ///
  /// the answer goes through the user's calendar when the event is there, else as an iCalendar
  /// REPLY mailed to the organizer through the send path.
  func answer(_ card: InviteCard, in message: MailMessage, with partstat: ReplyPartstat)
    async throws -> InviteCard
  {
    var answered = card
    answered.answer = partstat.rawValue
    if let inCalendar = card.calendarEvent, inCalendar.selfResponse != nil {
      answered.calendarEvent = try await backend.respond(
        to: inCalendar, status: partstat.rawValue.lowercased())
      return answered
    }
    let from = sender(for: message)
    let attendee = card.selfPerson ?? CalendarPerson(email: from.email, name: from.name)
    let input = ReplyInput(
      event: card.event, attendee: attendee, partstat: partstat, now: Date().epochMs, comment: nil)
    let mail = try ICalendar.replyMail(input)
    // from the send-as address the invite went to, with its name, as Android's.
    let replyFrom =
      sending.senders.first {
        PlainAddress.addressKey($0.email) == PlainAddress.addressKey(attendee.email)
      } ?? from
    let draft = Draft(
      from: replyFrom, to: [Person(mail.to)],
      subject: mail.subject, body: mail.markdown,
      calendar: CalendarPart(method: "REPLY", content: try ICalendar.buildReply(input)))
    try sending.sendNow(draft)
    return answered
  }

  /// the selected thread ids.
  var selectedThreadIds: [String] {
    selected.compactMap(ListRowKey.threadId)
  }

  /// the selected todo ids.
  var selectedTodoIds: [String] { selected.compactMap(ListRowKey.todoId) }

  /// threads as the selection's rules take them.
  func selectedThreads(_ ids: [String]) -> [SelectedThread] {
    ids.compactMap { id in
      guard let thread = rowSummary(id) else { return nil }
      let status: SelectedThreadStatus =
        switch rowSnooze(id) {
        case .snoozed: .snoozed
        case .lapsed: .lapsed
        case .none: .none
        }
      return SelectedThread(id: id, labelIds: thread.labelIds.sorted(), status: status)
    }
  }

  /// todos as the selection's rules take them.
  func selectedTodos(_ ids: [String]) -> [SelectedTodo] {
    ids.compactMap(todo).map { SelectedTodo(id: $0.id, done: $0.done, pinned: $0.pinned) }
  }

  /// done and Move to inbox across the selected threads (`ViewFilterRules.inboxPlan`).
  var selectionInboxPlan: InboxPlan {
    ViewFilterRules.inboxPlan(
      selectedThreads(selectedThreadIds).map { thread in
        (
          id: thread.id,
          thread: FilteredThread(labelIds: thread.labelIds, snoozed: thread.status == .snoozed)
        )
      })
  }

  /// apply one of the selection's actions, then end the selection where
  /// `Selection.selectionAfter` says.
  func applyToSelection(_ action: SelectionBarAction) {
    let threadIds = selectedThreadIds
    let todoIds = selectedTodoIds
    let threadSet = selectedThreads(threadIds)
    let plan = Selection.selectionPlan(threadSet)
    let todoPlan = Selection.todoSelectionPlan(threadSet, todos: selectedTodos(todoIds))
    let after: SelectionAfter
    switch action {
    case .done:
      done(selectionInboxPlan.done, todos: todoPlan.done)
      after = Selection.selectionAfter(.done)
    case .inbox:
      moveToInbox(selectionInboxPlan.inbox)
      after = .clear
    case .wake:
      wake(plan.wake)
      after = Selection.selectionAfter(.wake)
    case .pin:
      setPinned(todoPlan.pin.threads, todoPlan.pin.on, todos: todoPlan.pin.todos)
      after = Selection.selectionAfter(.pin)
    case .read:
      setUnread(plan.unread.ids, plan.unread.on)
      after = Selection.selectionAfter(.unread)
    case .spam:
      setSpam(plan.spam.ids, plan.spam.on)
      after = Selection.selectionAfter(.spam)
    case .delete:
      if todoPlan.delete.untrash {
        moveToInbox(todoPlan.delete.threads)
      } else {
        trash(todoPlan.delete.threads, todos: todoPlan.delete.todos)
      }
      after = .clear
    case .snooze, .label:
      return
    }
    if after == .clear { selected = [] }
  }

  /// choose label `labelId` (named `name`) for threads `threadIds` and todos `todoIds`.
  ///
  /// threads carry it as a Gmail label, todos as a `#tag` in their text naming it. When every one
  /// carries it already it comes off all of them; otherwise it goes on those lacking it. Threads
  /// and texts share one undo. A name that can't be a tag leaves the todos as they are, and says
  /// so.
  func chooseLabel(
    _ labelId: String, name: String? = nil, threads threadIds: [String], todos todoIds: [String]
  ) {
    guard let name = name ?? label(labelId)?.name else { return }
    endTodoEdits(todoIds)
    let choice = labelChoice(labelId, name: name, threads: threadIds, todos: todoIds)
    if choice.state != .all && !choice.untaggable { recordTagUse([name]) }
    if !choice.add.isEmpty {
      relabel(choice.add, add: [labelId], remove: [])
    } else if !choice.remove.isEmpty {
      relabel(choice.remove, add: [], remove: [labelId])
    }
    retext(choice.edits)
    if choice.untaggable { sending.showNotice(Self.untaggableText(name)) }
  }

  /// what choosing label `name` for todos says when it can't be a todo's `#tag`.
  static func untaggableText(_ name: String) -> String {
    "\"\(name)\" can't be a #tag, so the todos keep their text."
  }

  /// whether every, some or none of threads `threadIds` and todos `todoIds` carry a label.
  func labelState(_ labelId: String, threads threadIds: [String], todos todoIds: [String])
    -> LabelChoiceState
  {
    if let name = label(labelId)?.name {
      labelChoice(labelId, name: name, threads: threadIds, todos: todoIds).state
    } else {
      .none
    }
  }

  // a label across threads and todos (`Selection.selectionLabelChoice`).
  private func labelChoice(
    _ labelId: String, name: String, threads threadIds: [String], todos todoIds: [String]
  ) -> SelectionLabelChoice {
    let todoTexts = todoIds.compactMap(todo).map { todo in (id: todo.id, text: todo.text) }
    return Selection.selectionLabelChoice(
      selectedThreads(threadIds), todos: todoTexts, label: (id: labelId, name: name))
  }

  // saves todos' new texts, joining the undo a label change just offered.
  private func retext(_ edits: [TodoTextEdit]) {
    let nowMs = Date().epochMs
    let before = edits.compactMap { edit in todo(edit.id) }
    if before.isEmpty { return }
    let undoBefore = undo?.id
    defer { heardAct(threads: [], todos: before.map(\.id), undoBefore: undoBefore) }
    for edit in edits {
      guard let current = todo(edit.id) else { continue }
      saveTodo(TodoRules.withText(current, text: edit.text, now: nowMs))
    }
    offerUndo(UndoEntry(kind: .label, todos: before))
  }
}

/// a done or snooze the phone confirms with haptics; `count` makes each one a new trigger.
struct ActionFeedback: Equatable {
  /// what was done.
  enum Kind {
    /// marked done.
    case done
    /// snoozed.
    case snooze
  }

  /// what was done.
  var kind: Kind
  /// how many have been confirmed this session, this one included.
  var count: Int
}
