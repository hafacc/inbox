import FirebaseFirestore
import FirebaseFunctions
import Foundation
import InboxCore
import WebKit

/// the signed-in account: Gmail, People, Calendar and its Firestore state.
///
/// the device reaches Gmail, People and Calendar straight with the user's token, and follows the
/// account's Firestore state with listeners, as Android's `FirestoreListener`s do. Mail is kept on
/// the device by an `OfflineCopy`: once it is filled the inbox's lists come from it, saved threads
/// open from it, and every list falls back to its last loaded rows offline.
@MainActor
final class GoogleBackend: MailBackend {
  let email: String
  weak var decrypter: (any MailDecrypting)? {
    didSet { savedCopy.decrypter = decrypter }
  }
  var onSavedMailChange: (@MainActor (_ listsChanged: Bool) -> Void)?
  let keyVault: any KeyVault
  let keyCache: any KeyCacheStore
  let decryptedStore: DecryptedStore
  let queueStore: QueueStore
  let draftStore: DraftStore
  /// the signed-in account's Firebase uid.
  let uid: String
  private let auth: GoogleAuth
  private let gmail: GmailClient
  private let relay: ConnectionRelay
  private let store: MailStore
  private let savedCopy: OfflineCopy
  private let people: PeopleClient
  private let calendar: CalendarClient
  private let firestore = Firestore.firestore()
  // set once the session stops following the account: sign-out then terminates the Firestore
  // instance, and a call on a terminated one raises an exception nothing can catch.
  private var closed = false
  private var state = AccountState()
  private var snoozesLoaded = false
  private var listeners: [ListenerRegistration] = []
  private var continuations: [UUID: AsyncStream<AccountState>.Continuation] = [:]

  /// gmail's search for Done: archived mail that isn't spam, trash, sent or a draft.
  static let doneQuery = "-in:inbox -in:spam -in:trash -in:sent -in:draft"

  /// the backend for the signed-in user `uid`.
  init(auth: GoogleAuth, uid: String) {
    self.auth = auth
    self.uid = uid
    email = auth.email
    let relay = ConnectionRelay()
    self.relay = relay
    gmail = GmailClient(tokens: auth.tokens, transport: ObservedTransport(report: relay.reporter()))
    store = MailStore(account: uid)
    savedCopy = OfflineCopy(gmail: gmail, store: store)
    people = PeopleClient(tokens: auth.tokens)
    calendar = CalendarClient(tokens: auth.tokens)
    keyVault = KeychainVault(account: uid)
    keyCache = FileKeyCache(account: uid)
    decryptedStore = DecryptedStore(account: uid)
    queueStore = QueueStore(account: uid)
    draftStore = DraftStore(account: uid)
    QueueStore.dropOthers(keeping: uid)
    DraftStore.dropOthers(keeping: uid)
    MailModel.dropPendingRetags(keeping: email)
    UserDefaults.standard.removeObject(forKey: Self.forcedOutKey)
    savedCopy.snoozed = { [weak self] in self?.snoozedNow ?? [] }
    store.keptRows = { [weak self] in
      if let self, self.snoozesLoaded, self.state.todosLoaded {
        Set(self.state.snoozes.keys).union(self.state.emailTodos.keys)
      } else {
        nil
      }
    }
    savedCopy.dropDecrypted = { [weak self] ids in self?.decryptedStore.remove(threadIds: ids) }
    savedCopy.onChange = { [weak self] listsChanged in self?.onSavedMailChange?(listsChanged) }
    Task { [decryptedStore, savedCopy] in
      await decryptedStore.load()
      await savedCopy.ready()
      decryptedStore.prune(keeping: savedCopy.savedIds)
    }
    follow()
    Task { await PushDevices.shared.register(uid: uid) }
  }

  var accountId: String { uid }

  var onConnection: (@MainActor (ConnectionEvent) -> Void)? {
    get { relay.handler }
    set { relay.handler = newValue }
  }

  // threads whose snooze is still ahead.
  private var snoozedNow: Set<String> {
    let nowMs = Date().epochMs
    return Set(
      state.snoozes.filter { _, doc in (doc.snoozeDoc().snoozeUntil ?? 0) > nowMs }.keys)
  }

  /// whether the session still follows the account, so its Firestore instance may be used.
  var live: Bool { !closed }

  // the Firestore instance while the session is live.
  private var database: Firestore {
    get throws {
      guard !closed else { throw CancellationError() }
      return firestore
    }
  }

  // the account's document while the session is live.
  private var user: DocumentReference {
    get throws { try database.collection("users").document(uid) }
  }

  private func publish() {
    for continuation in continuations.values {
      continuation.yield(state)
    }
  }

  private func follow() {
    let user = firestore.collection("users").document(uid)
    listeners.append(
      user.addSnapshotListener { [weak self] snapshot, _ in
        let fields = FirestoreValues.fields(snapshot?.data())
        let loaded = snapshot != nil
        MainActor.assumeIsolated {
          guard let self else { return }
          self.state.settings = AccountSettings(fields: fields["settings"]?.objectValue ?? [:])
          if loaded { self.state.profileLoaded = true }
          self.state.hafaAddress = fields["address"]?.stringValue
          self.state.addressActive = fields["addressSetup"]?["status"]?.stringValue == "active"
          let setup = fields["addressSetup"]
          self.state.addressSetup = setup?["status"]?.stringValue.map { status in
            SetupState(
              status: status, errorCode: setup?["error"]?["code"]?.stringValue,
              updatedAt: setup?["updatedAt"]?.int64Value)
          }
          self.state.displayName = fields["displayName"]?.stringValue
          self.state.pgp = PgpRecord(fields["pgp"])
          self.publish()
        }
      })
    listeners.append(
      collection("threads", of: user) { [weak self] documents in
        self?.state.snoozes = Dictionary(
          uniqueKeysWithValues: documents.map { ($0.0, ThreadSnoozeDoc(fields: $0.1)) })
        self?.snoozesLoaded = true
      })
    listeners.append(
      collection("todos", of: user) { [weak self] documents in
        let now = Date().epochMs
        var todos: [Todo] = []
        var emailTodos: [EmailTodo] = []
        for (id, fields) in documents {
          if LinkedTodos.isEmailTodoDoc(fields) {
            emailTodos.append(LinkedTodos.readEmailTodo(id: id, data: fields, now: now))
          } else {
            let todo = TodoRules.readTodo(id: id, data: fields, now: now)
            if !todo.deleted { todos.append(todo) }
          }
        }
        self?.state.todos = todos
        self?.state.emailTodos = LinkedTodos.emailTodosByThread(emailTodos)
        self?.state.todosLoaded = true
      })
    listeners.append(
      user.collection("outbox").addSnapshotListener(includeMetadataChanges: true) {
        [weak self] snapshot, _ in
        guard let snapshot else { return }
        let documents = snapshot.documents.map {
          ($0.documentID, FirestoreValues.fields($0.data()))
        }
        // the offline cache may lack docs written elsewhere; only the server's answer counts.
        let fromServer = !snapshot.metadata.isFromCache
        MainActor.assumeIsolated {
          guard let self else { return }
          self.state.outbox = documents.compactMap { OutboxDoc(id: $0.0, fields: $0.1) }
            .sorted { $0.sendAt < $1.sendAt }
          if fromServer { self.state.outboxLoaded = true }
          self.publish()
        }
      })
    for kind in [StatsKind.snooze, .send] {
      listeners.append(
        statsDocument(kind, of: user).addSnapshotListener { [weak self] snapshot, _ in
          let stats = SnoozeStatsWire.sharedFromWire(
            snapshot?.data().map { JSONValue.object(FirestoreValues.fields($0)) })
          MainActor.assumeIsolated {
            switch kind {
            case .snooze: self?.state.snoozeStats = stats
            case .send: self?.state.sendStats = stats
            }
            self?.publish()
          }
        })
    }
    listeners.append(
      tagUsesDocument(of: user).addSnapshotListener { [weak self] snapshot, _ in
        let uses = FirestoreValues.fields(snapshot?.data())["uses"]?.objectValue ?? [:]
        let record = uses.compactMapValues(\.int64Value)
        MainActor.assumeIsolated {
          self?.state.tagUses = record
          self?.publish()
        }
      })
    listeners.append(
      collection("labelPrefs", of: user) { [weak self] documents in
        self?.state.labelPrefs = Dictionary(
          uniqueKeysWithValues: documents.map { ($0.0, JSONValue.object($0.1)) })
      })
  }

  private func statsDocument(_ kind: StatsKind, of user: DocumentReference) -> DocumentReference {
    user.collection("meta").document(kind.docName)
  }

  private func tagUsesDocument(of user: DocumentReference) -> DocumentReference {
    user.collection("meta").document("tagUses")
  }

  // a listener delivering an error ends for good; Firestore's SDK reconnects on its own otherwise.
  private func collection(
    _ name: String, of user: DocumentReference,
    apply: @escaping @MainActor ([(String, [String: JSONValue])]) -> Void
  ) -> ListenerRegistration {
    user.collection(name).addSnapshotListener { [weak self] snapshot, _ in
      guard let snapshot else { return }
      let documents = snapshot.documents.map { ($0.documentID, FirestoreValues.fields($0.data())) }
      MainActor.assumeIsolated {
        apply(documents)
        self?.publish()
      }
    }
  }

  func labels() async throws -> [MailLabel] {
    try await gmail.listLabels().compactMap { label in
      LabelDisplay.label(label, prefs: state.labelPrefs[label.id])
    }
  }

  func draftThreadCount() async throws -> Int {
    Int(try await gmail.getLabel(id: SystemLabel.draft).threadsTotal ?? 0)
  }

  private func options(for view: MailView, pageToken: String?) -> ThreadListOptions {
    switch view {
    case .inbox: ThreadListOptions(labelIds: [SystemLabel.inbox], pageToken: pageToken)
    case .done: ThreadListOptions(query: Self.doneQuery, pageToken: pageToken)
    case .sent: ThreadListOptions(labelIds: [SystemLabel.sent], pageToken: pageToken)
    case .drafts: ThreadListOptions(labelIds: [SystemLabel.draft], pageToken: pageToken)
    case .spam:
      ThreadListOptions(labelIds: [SystemLabel.spam], pageToken: pageToken, includeSpamTrash: true)
    case .label(let id): ThreadListOptions(labelIds: [id], pageToken: pageToken)
    case .search(let query):
      ThreadListOptions(
        query: query, pageToken: pageToken,
        includeSpamTrash: SearchScopeRules.searchScope(query).includeSpamTrash)
    case .snoozed, .todos, .outbox: ThreadListOptions(labelIds: [SystemLabel.inbox], maxResults: 1)
    }
  }

  // the key a list is kept under on the device; nil for a search, which offline search answers.
  private func listKey(_ view: MailView) -> String? {
    switch view {
    case .inbox: "inbox"
    case .done: "done"
    case .sent: "sent"
    case .drafts: "drafts"
    case .spam: "spam"
    case .label(let id): "label:\(id)"
    case .search, .snoozed, .todos, .outbox: nil
    }
  }

  // the filled saved copy's threads for a list of the inbox's own threads, newest first; nil for
  // any other list.
  private func savedList(_ options: ThreadListOptions) async -> [ThreadSummary]? {
    await savedCopy.ready()
    guard options.pageToken == nil, savedCopy.filled,
      let labels = OfflineSync.savedListLabels(
        labelIds: options.labelIds, query: options.query,
        includeSpamTrash: options.includeSpamTrash)
    else { return nil }
    return savedCopy.savedRows(labels).sorted { $0.lastDate > $1.lastDate }
  }

  // a list's page from Gmail, kept on the device; offline, the first page as last loaded.
  private func listed(_ options: ThreadListOptions, key: String?, priority: CallPriority)
    async throws -> ThreadPage
  {
    if let saved = await savedList(options) {
      return ThreadPage(threads: saved, nextPageToken: nil)
    }
    do {
      let list = try await gmail.listThreads(options, priority: priority)
      let ids = (list.threads ?? []).map(\.id)
      let threads = try await summaries(ids: ids, priority: priority)
      if let key {
        let before = options.pageToken == nil ? [] : store.list(key)?.ids ?? []
        store.putList(
          key,
          SavedList(
            ids: before + ids.filter { !before.contains($0) },
            nextPageToken: list.nextPageToken))
      }
      return ThreadPage(threads: threads, nextPageToken: list.nextPageToken)
    } catch {
      guard ConnectionErrors.isOffline(error), options.pageToken == nil, let key,
        let saved = store.list(key)
      else { throw error }
      noteUnanswered(error)
      return ThreadPage(
        threads: saved.ids.compactMap(store.row), nextPageToken: saved.nextPageToken)
    }
  }

  // a call that failed before reaching Gmail (a token it couldn't get) still says the app is
  // offline.
  private func noteUnanswered(_ error: Error) {
    if let event = ConnectionErrors.event(error) { onConnection?(event) }
  }

  func threads(in view: MailView, pageToken: String?) async throws -> ThreadPage {
    try await listed(
      options(for: view, pageToken: pageToken), key: listKey(view), priority: .visible)
  }

  func inboxThreads(query: String, pageToken: String?) async throws -> ThreadPage {
    try await listed(
      ThreadListOptions(
        labelIds: [SystemLabel.inbox], query: query.isEmpty ? nil : query, pageToken: pageToken),
      key: listKey(.inbox), priority: .visible)
  }

  func bundleThreads(labelId: String, pageToken: String?, priority: CallPriority) async throws
    -> ThreadPage
  {
    try await listed(
      bundleOptions(labelId, pageToken: pageToken), key: bundleKey(labelId), priority: priority)
  }

  func threadStubs(labelIds: [String], limit: Int) async throws -> [GmailThreadStub] {
    var stubs: [GmailThreadStub] = []
    var pageToken: String?
    repeat {
      let page = try await gmail.listThreads(
        ThreadListOptions(labelIds: labelIds, pageToken: pageToken, maxResults: min(limit, 500)))
      stubs += page.threads ?? []
      pageToken = page.nextPageToken
    } while pageToken != nil && stubs.count < limit
    return Array(stubs.prefix(limit))
  }

  private func bundleOptions(_ labelId: String, pageToken: String? = nil) -> ThreadListOptions {
    ThreadListOptions(
      labelIds: [SystemLabel.inbox, labelId], pageToken: pageToken,
      maxResults: pageToken == nil ? Bundles.firstPage : Bundles.pageSize)
  }

  private func bundleKey(_ labelId: String) -> String { "bundle:\(labelId)" }

  // a list as the device holds it: from the filled saved copy, else as last loaded.
  private func savedPage(_ options: ThreadListOptions, key: String?) async -> ThreadPage? {
    if let saved = await savedList(options) {
      ThreadPage(threads: saved, nextPageToken: nil)
    } else if let key, let saved = store.list(key) {
      ThreadPage(threads: saved.ids.compactMap(store.row), nextPageToken: saved.nextPageToken)
    } else {
      nil
    }
  }

  func savedThreads(in view: MailView) async -> ThreadPage? {
    await savedPage(options(for: view, pageToken: nil), key: listKey(view))
  }

  func savedBundleThreads(labelId: String) async -> ThreadPage? {
    await savedPage(bundleOptions(labelId), key: bundleKey(labelId))
  }

  func gmailPausedUntil() async -> Int64 {
    await gmail.pacer.pausedUntil
  }

  func attachment(messageId: String, attachmentId: String) async throws -> String {
    try await gmail.getAttachment(messageId: messageId, attachmentId: attachmentId)
  }

  func calendarEvent(iCalUID: String, occurrenceStart: Int64?) async throws
    -> GoogleCalendarEvent?
  {
    try await calendar.findEvent(iCalUID: iCalUID, occurrenceStart: occurrenceStart)
  }

  func overlapping(start: Int64, end: Int64, exceptICalUID: String?) async throws
    -> [GoogleCalendarEvent]
  {
    try await calendar.overlapping(start: start, end: end, exceptICalUID: exceptICalUID)
  }

  func respond(to event: GoogleCalendarEvent, status: String) async throws -> GoogleCalendarEvent {
    try await calendar.respond(to: event, status: status)
  }

  func unsubscribeOneClick(messageId: String, url: String, post: String) async -> OneClickResult {
    do {
      let result = try await Functions.functions(region: FirebaseConfig.functionsRegion)
        .httpsCallable("unsubscribe").call(["messageId": messageId, "url": url, "post": post])
      return (result.data as? [String: Any])?["ok"] as? Bool == true ? .unsubscribed : .failed
    } catch {
      if GoogleAuth.isReauth(error) || error is ReauthNeeded {
        return .signIn
      } else if ConnectionErrors.isOffline(error) {
        return .offline
      } else {
        return .failed
      }
    }
  }

  func isOffline(_ error: Error) -> Bool {
    ConnectionErrors.isOffline(error)
  }

  func setImageSender(_ address: String, always: Bool) async throws {
    let key = PlainAddress.addressKey(address)
    guard !key.isEmpty else { return }
    if always {
      try await user.setData(["settings": ["imageSenders": [key: true]]], merge: true)
    } else {
      try await user.updateData([
        FieldPath(["settings", "imageSenders", key]): FieldValue.delete()
      ])
    }
  }

  // saved threads' rows are kept current by the copy's sync once it is filled, so only the rest
  // are read; offline, those come from the rows last read.
  func summaries(ids: [String], priority: CallPriority) async throws -> [ThreadSummary] {
    await savedCopy.ready()
    var found: [String: ThreadSummary] = [:]
    if savedCopy.filled {
      for id in ids where savedCopy.isSaved(id) { found[id] = store.row(id) }
    }
    let missing = ids.filter { found[$0] == nil }
    do {
      for summary in try await read(missing, priority: priority) { found[summary.id] = summary }
      store.putRows(missing.compactMap { found[$0] })
    } catch {
      guard ConnectionErrors.isOffline(error) else { throw error }
      noteUnanswered(error)
      for id in missing { found[id] = store.row(id) }
      if found.isEmpty && !ids.isEmpty { throw error }
    }
    return ids.compactMap { found[$0] }
  }

  private func read(_ ids: [String], priority: CallPriority) async throws -> [ThreadSummary] {
    let gmail = gmail
    var found: [String: ThreadSummary] = [:]
    try await withThrowingTaskGroup(of: ThreadSummary?.self) { group in
      var started = 0
      for id in ids {
        if started >= 8, let summary = try await group.next() {
          if let summary { found[summary.id] = summary }
        }
        group.addTask {
          GmailReading.summary(try await gmail.getThread(id: id, full: false, priority: priority))
        }
        started += 1
      }
      for try await summary in group {
        if let summary { found[summary.id] = summary }
      }
    }
    return ids.compactMap { found[$0] }
  }

  // once the copy is filled a saved thread opens from the device, asking Gmail nothing: the
  // copy's sync keeps it current. Before that it is read from Gmail and saved, and opens from the
  // device only offline.
  func thread(id: String) async throws -> MailThread {
    await savedCopy.ready()
    if savedCopy.filled, let body = await savedCopy.body(id) {
      savedCopy.noteOpened(id)
      return await openedSaved(body.thread)
    }
    do {
      let thread = try await gmail.getThread(id: id, full: true)
      let shown = try await opened(thread)
      await savedCopy.noteRead([thread], opened: true)
      return shown
    } catch {
      guard ConnectionErrors.isOffline(error), let body = await savedCopy.body(id) else {
        throw error
      }
      noteUnanswered(error)
      savedCopy.noteOpened(id)
      return await openedSaved(body.thread)
    }
  }

  func savedThread(id: String) async -> MailThread? {
    await savedCopy.ready()
    if savedCopy.filled, let body = await savedCopy.body(id) {
      return await openedSaved(body.thread)
    } else {
      return nil
    }
  }

  private func opened(_ thread: GmailThread) async throws -> MailThread {
    let messages =
      try await decrypter?.messages(of: thread) ?? (thread.messages ?? []).map(GmailReading.message)
    return MailThread(
      id: thread.id, subject: messages.first?.subject ?? "",
      labelIds: Set((thread.messages ?? []).flatMap { $0.labelIds ?? [] }), messages: messages)
  }

  // a saved thread as the screen shows it; an encrypted message the device can't open without
  // Gmail shows as it was saved.
  private func openedSaved(_ thread: GmailThread) async -> MailThread {
    if let shown = try? await opened(thread) { return shown }
    let messages = (thread.messages ?? []).map(GmailReading.message)
    return MailThread(
      id: thread.id, subject: messages.first?.subject ?? "",
      labelIds: Set((thread.messages ?? []).flatMap { $0.labelIds ?? [] }), messages: messages)
  }

  func messageHeaders(threadId: String, priority: CallPriority) async throws -> [GmailMessage] {
    try await gmail.getThread(id: threadId, full: false, priority: priority).messages ?? []
  }

  func messageRecipients(threadId: String, messageId: String) async throws -> ReplyParticipants {
    if let saved = await savedCopy.body(threadId)?.thread.messages?.first(where: {
      $0.id == messageId
    }) {
      return Compose.replyParticipants(saved)
    }
    return Compose.replyParticipants(
      try await gmail.getMessageRecipients(id: messageId, priority: .background))
  }

  func messagePage(query: String, pageToken: String?, priority: CallPriority) async throws
    -> GmailMessageList
  {
    try await gmail.listMessages(query: query, pageToken: pageToken, priority: priority)
  }

  func threadIds(matching query: String, limit: Int) async throws -> (ids: [String], more: Bool) {
    var ids: [String] = []
    var pageToken: String?
    repeat {
      let page = try await gmail.listThreads(
        ThreadListOptions(query: query, pageToken: pageToken, maxResults: min(limit, 100)))
      ids += (page.threads ?? []).map(\.id)
      pageToken = page.nextPageToken
    } while pageToken != nil && ids.count < limit
    return (Array(ids.prefix(limit)), pageToken != nil || ids.count > limit)
  }

  func createFilter(_ filter: GmailFilter) async throws -> String? {
    try await gmail.createFilter(filter).id
  }

  func filters() async throws -> [GmailFilter] {
    try await gmail.listFilters()
  }

  func deleteFilter(id: String) async throws {
    do {
      try await gmail.deleteFilter(id: id)
    } catch let error as GoogleAPIError where error.status == 404 {
      return
    }
  }

  func createLabel(name: String, color: LabelColorInput?) async throws -> String {
    do {
      return try await gmail.createLabel(name: name, color: color).id
    } catch let error as GoogleAPIError where error.status == 409 {
      let named = try await gmail.listLabels().map { label in
        NamedLabel(id: label.id, name: label.name, type: label.type ?? "user")
      }
      guard let existing = LabelNames.labelNamed(named, name: name) else { throw error }
      return existing.id
    }
  }

  func updateLabel(id: String, name: String?, color: LabelColorInput?) async throws {
    _ = try await gmail.updateLabel(id: id, name: name, color: color)
  }

  func saveLabelPrefs(labelId: String, patch: [String: JSONValue]) async throws {
    try await user.collection("labelPrefs").document(labelId)
      .setData(FirestoreValues.document(patch), merge: true)
  }

  func deleteLabelPrefs(labelId: String) async throws {
    try await user.collection("labelPrefs").document(labelId).delete()
  }

  func forwardingAddresses() async -> [String] {
    (try? await gmail.listForwardingAddresses()) ?? []
  }

  func modify(threadId: String, add: [String], remove: [String]) async throws {
    try await gmail.modifyThread(id: threadId, add: add, remove: remove)
    await savedCopy.noteModified(threadId, add: add, remove: remove)
  }

  func setSnooze(threadId: String, until: String?, watermark: String?) async throws {
    let document = try user.collection("threads").document(threadId)
    if let until {
      try await document.setData(
        FirestoreValues.document(
          ThreadSnoozeDoc(snoozeUntil: until, snoozeWatermark: watermark).fields))
    } else {
      try await document.delete()
    }
  }

  // every field is written, as the rules check a whole doc; the server stamps the change.
  private func writeTodo(id: String, _ fields: [String: JSONValue]) async throws {
    var data = FirestoreValues.document(fields)
    data["serverModifiedAt"] = FieldValue.serverTimestamp()
    try await user.collection("todos").document(id).setData(data)
  }

  func saveTodo(_ todo: Todo) async throws {
    try await writeTodo(id: todo.id, TodoRules.todoFields(todo).data)
  }

  func saveEmailTodo(_ todo: EmailTodo) async throws {
    try await writeTodo(id: todo.id, LinkedTodos.emailTodoFields(todo).data)
  }

  func todo(id: String) async throws -> Todo? {
    let document = try await user.collection("todos").document(id).getDocument()
    guard let data = document.data() else { return nil }
    let fields = FirestoreValues.fields(data)
    if LinkedTodos.isEmailTodoDoc(fields) {
      return nil
    } else {
      return TodoRules.readTodo(id: id, data: fields, now: Date().epochMs)
    }
  }

  func serverTodos() async throws -> (todos: [Todo], emailTodos: [EmailTodo]) {
    let found = try await user.collection("todos").whereField("deleted", isEqualTo: false)
      .getDocuments(source: .server)
    let now = Date().epochMs
    var todos: [Todo] = []
    var emailTodos: [EmailTodo] = []
    for document in found.documents {
      let fields = FirestoreValues.fields(document.data())
      if LinkedTodos.isEmailTodoDoc(fields) {
        emailTodos.append(
          LinkedTodos.readEmailTodo(id: document.documentID, data: fields, now: now))
      } else {
        todos.append(TodoRules.readTodo(id: document.documentID, data: fields, now: now))
      }
    }
    return (todos, emailTodos)
  }

  func history(startHistoryId: String, pageToken: String?) async throws -> HistoryPage {
    let page = try await gmail.listHistory(
      startHistoryId: startHistoryId, pageToken: pageToken, priority: .background)
    return HistoryPage(
      records: (page.history ?? []).map(\.scanned), nextPageToken: page.nextPageToken)
  }

  // counts are only ever added to, on the server, so no device overwrites another's.
  func saveStats(_ kind: StatsKind, _ change: StatsChange) async throws {
    var fields: [String: Any] = [:]
    if !change.deltas.sets.isEmpty {
      fields[SnoozeStatsWire.sharedSetsField] = change.deltas.sets.mapValues {
        FieldValue.increment($0)
      }
    }
    if !change.deltas.tod.isEmpty {
      fields["tod"] = change.deltas.tod.mapValues { FieldValue.increment($0) }
    }
    if change.writesLastCustom {
      fields["lastCustom"] =
        change.lastCustom.map { ["target": $0.target, "at": $0.at] as [String: Any] } ?? NSNull()
    }
    guard !fields.isEmpty else { return }
    try await statsDocument(kind, of: user).setData(fields, merge: true)
  }

  // a merge, so devices recording at once keep both.
  func saveTagUses(_ change: TagRecordChange, at time: Int64) async throws {
    var uses: [String: Any] = [:]
    for key in change.drop { uses[key] = FieldValue.delete() }
    for key in change.set { uses[key] = time }
    try await tagUsesDocument(of: user).setData(["uses": uses], merge: true)
  }

  func saveDraft(_ draft: Draft, draftId: String?, mime: String) async throws -> GmailDraftRef {
    let saved: GmailDraft
    if let draftId {
      do {
        saved = try await gmail.updateDraft(id: draftId, mime: mime, threadId: draft.threadId)
      } catch let error as GoogleAPIError where error.isNotFound {
        // deleted elsewhere (or already sent): saved as a new draft.
        saved = try await gmail.createDraft(mime: mime, threadId: draft.threadId)
      }
    } else {
      saved = try await gmail.createDraft(mime: mime, threadId: draft.threadId)
    }
    return GmailDraftRef(
      draftId: saved.id, messageId: saved.message?.id ?? "",
      threadId: saved.message?.threadId ?? "")
  }

  func deleteDraft(id: String) async throws {
    try await gmail.deleteDraft(id: id)
  }

  func draft(id: String) async throws -> Draft {
    var gmailDraft = try await gmail.getDraft(id: id)
    if let message = gmailDraft.message, let decrypter {
      gmailDraft.message = try await decrypter.openDraft(message)
    }
    var repliedTo: MailMessage?
    if let message = gmailDraft.message, let threadId = message.threadId,
      let inReplyTo = ComposeReply.messageIds(
        message.payload?.mimePart.headers.flatMap { Mime.headerValue($0, "In-Reply-To") }
      ).first
    {
      repliedTo = try? await thread(id: threadId).messages.last { original in
        ComposeReply.messageIds(original.messageIdHeader).first == inReplyTo
      }
    }
    var draft = GmailReading.draft(gmailDraft, repliedTo: repliedTo)
    if let message = gmailDraft.message {
      draft.attachments = try await attachments(of: GmailReading.message(message))
    }
    return draft
  }

  // a reopened draft's files, its inline images first, fetched, so saving or sending it again
  // keeps them.
  private func attachments(of message: MailMessage) async throws -> [DraftAttachment] {
    var files: [DraftAttachment] = []
    for part in message.body.inline {
      var base64 = part.data
      if base64 == nil, let attachmentId = part.attachmentId {
        base64 = try await attachment(messageId: message.id, attachmentId: attachmentId)
      }
      guard let base64 else { continue }
      let subtype = part.mimeType.split(separator: "/", maxSplits: 1).dropFirst().first ?? "img"
      files.append(
        DraftAttachment(
          filename: "image.\(subtype)", mimeType: part.mimeType,
          data: Data(Mime.decodeBase64Url(base64)), contentId: part.contentId))
    }
    for part in message.body.attachments {
      var base64 = part.data
      if base64 == nil, let attachmentId = part.attachmentId {
        base64 = try await attachment(messageId: message.id, attachmentId: attachmentId)
      }
      guard let base64 else { continue }
      files.append(
        DraftAttachment(
          filename: part.filename, mimeType: part.mimeType, data: Data(Mime.decodeBase64Url(base64))
        ))
    }
    return files
  }

  func draftPage(pageToken: String?) async throws -> (refs: [GmailDraftRef], next: String?) {
    let page = try await gmail.listDrafts(pageToken: pageToken)
    let refs = (page.drafts ?? []).map { draft in
      GmailDraftRef(
        draftId: draft.id, messageId: draft.message?.id ?? "",
        threadId: draft.message?.threadId ?? "")
    }
    return (refs, page.nextPageToken)
  }

  func draftHeaders(id: String) async throws -> (messageId: String, headers: [HeaderLine]) {
    let draft = try await gmail.getDraft(id: id, full: false)
    guard let message = draft.message else {
      throw GoogleAPIError(status: 404, message: "draft has no message")
    }
    let headers = (message.payload?.headers ?? []).map {
      HeaderLine(name: $0.name, value: $0.value)
    }
    return (message.id, headers)
  }

  func setDraftBcc(id: String, bcc: [Person]) async throws {
    let draft = try await gmail.getDraft(id: id, full: false)
    guard let message = draft.message else { return }
    let raw = Mime.decodeBase64Url(try await gmail.getRawMessage(id: message.id).raw ?? "")
    let mime = try OutboxCopies.withBccHeader(
      String(decoding: raw, as: UTF8.self), bcc.map(\.mailbox))
    _ = try await gmail.updateDraft(
      id: id, mime: mime, threadId: message.threadId.flatMap { $0.isEmpty ? nil : $0 })
  }

  func sendDraft(id: String) async throws -> SentMessage {
    let sent = try await gmail.sendDraft(id: id)
    return SentMessage(messageId: sent.id, threadId: sent.threadId ?? "")
  }

  func sendAs() async -> [GmailSendAs] {
    (try? await gmail.listSendAs()) ?? []
  }

  func claimAddress(name: String) async throws {
    _ = try await Functions.functions(region: FirebaseConfig.functionsRegion)
      .httpsCallable("claimAddress").call(["name": name])
  }

  func formerAddress() async throws -> String? {
    let result = try await Functions.functions(region: FirebaseConfig.functionsRegion)
      .httpsCallable("formerAddress").call()
    return (result.data as? [String: Any])?["address"] as? String
  }

  func checkAddress() async throws {
    _ = try await Functions.functions(region: FirebaseConfig.functionsRegion)
      .httpsCallable("checkAddress").call()
  }

  func addressErrorText(_ error: Error) -> String {
    let details = (error as NSError).userInfo[FunctionsErrorDetailsKey] as? [String: Any]
    if ConnectionErrors.isOffline(error) {
      return "You're offline."
    } else {
      return AddressName.reasonText(
        details?["reason"] as? String, address: details?["address"] as? String)
        ?? "Something went wrong. Try again."
    }
  }

  // the outbox while the session is live.
  private var outbox: CollectionReference {
    get throws { try user.collection("outbox") }
  }

  func writeOutbox(
    id: String, draftId: String, from: String, sendAt: Int64, chosenAt: Int64?, threadId: String?
  ) {
    let data: [String: Any] = [
      "draftId": draftId, "from": from, "status": OutboxStatus.waiting.rawValue,
      "sendAt": Timestamp(date: Date(epochMs: sendAt)),
      "chosenAt": chosenAt.map { Timestamp(date: Date(epochMs: $0)) } ?? NSNull(),
      "threadId": threadId ?? NSNull(),
    ]
    try? outbox.document(id).setData(data)
  }

  func deleteOutbox(id: String) {
    try? outbox.document(id).delete()
  }

  func claimDirect(
    id: String, draftId: String, claim: DeviceClaim,
    mayClaim: @escaping @Sendable (DirectSendDoc?) -> Bool
  ) async throws -> Bool {
    let ref = try outbox.document(id)
    nonisolated(unsafe) let database = try database
    let claimed: Bool = try await withCheckedThrowingContinuation { continuation in
      database.runTransaction(
        { transaction, errorPointer -> Any? in
          let snapshot: DocumentSnapshot
          do {
            snapshot = try transaction.getDocument(ref)
          } catch {
            errorPointer?.pointee = error as NSError
            return nil
          }
          let data = snapshot.data() ?? [:]
          let stored: DirectSendDoc? =
            if snapshot.exists, let sendAt = data["sendAt"] as? Timestamp {
              DirectSendDoc(
                status: data["status"] as? String ?? "", sendAt: sendAt.dateValue().epochMs,
                fields: Array(data.keys))
            } else {
              nil
            }
          let claimed = data["draftId"] as? String == draftId && mayClaim(stored)
          if claimed {
            transaction.updateData(
              [
                "status": OutboxStatus.sending.rawValue,
                "claimedAt": FieldValue.serverTimestamp(),
                "firstAttemptAt": FieldValue.serverTimestamp(),
                "inFlightAt": FieldValue.serverTimestamp(),
                "via": SendRoute.gmail.rawValue,
                "draftMessageId": claim.draftMessageId,
                "messageIdHeader": claim.messageIdHeader ?? NSNull(),
                "deviceClaim": claim.deviceClaim,
              ], forDocument: ref)
          }
          return claimed
        },
        completion: { answer, error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume(returning: answer as? Bool ?? false)
          }
        })
    }
    return claimed
  }

  func recordDirectSent(id: String, sent: SentMessage, deviceClaim: String) {
    try? outbox.document(id).updateData([
      "deviceClaim": deviceClaim, "status": OutboxStatus.sent.rawValue,
      "sentAt": FieldValue.serverTimestamp(), "messageId": sent.messageId,
      "threadId": sent.threadId, "filed": true, "rejected": [String](),
      "inFlightAt": FieldValue.delete(),
    ])
  }

  func recordDirectRefused(id: String, message: String, deviceClaim: String) {
    try? outbox.document(id).updateData([
      "deviceClaim": deviceClaim, "status": OutboxStatus.failed.rawValue,
      "error": ["code": "rejected", "message": message],
      "failedAt": FieldValue.serverTimestamp(), "inFlightAt": FieldValue.delete(),
    ])
  }

  func lookupKey(_ address: String) async -> KeyAnswer {
    await KeyLookup.fetch(address)
  }

  func adminUpdates() -> AsyncStream<Bool> {
    auth.adminUpdates(uid: uid)
  }

  func rawMessage(id: String) async throws -> [UInt8] {
    Mime.decodeBase64Url(try await gmail.getRawMessage(id: id).raw ?? "")
  }

  func writePgp(_ record: PgpRecord?) async throws {
    guard let record else {
      try await user.updateData(["pgp": FieldValue.delete()])
      return
    }
    let kdf = record.recoverySealed.kdf
    let pgp: [String: Any] = [
      "publicKey": record.publicKey,
      "sealed": record.sealed.map { copy in
        [
          "credentialId": copy.credentialId, "salt": copy.salt,
          "sealedPrivateKey": copy.sealedPrivateKey, "name": String(copy.name.prefix(100)),
          "addedAt": Timestamp(date: Date(epochMs: copy.addedAt)),
        ] as [String: Any]
      },
      "recoverySealed": [
        "salt": record.recoverySealed.salt,
        "sealedPrivateKey": record.recoverySealed.sealedPrivateKey,
        "kdf": [
          "name": kdf.name, "memoryKiB": Int64(kdf.memoryKiB), "iterations": Int64(kdf.iterations),
          "parallelism": Int64(kdf.parallelism),
        ] as [String: Any],
      ] as [String: Any],
    ]
    try await user.updateData(["pgp": pgp])
  }

  func savedContacts() async -> [Contact] {
    await store.contacts()
  }

  func allContacts() async throws -> [Contact] {
    var contacts: [Contact] = []
    for source in ContactSource.allCases {
      var pageToken: String?
      for _ in 0..<Self.maxContactPages {
        let page = try await people.page(source, pageToken: pageToken)
        contacts += page.contacts
        guard let next = page.nextPageToken else { break }
        pageToken = next
      }
    }
    await store.putContacts(contacts)
    return contacts
  }

  // at most this many pages of 1000 per contacts list, as Android.
  private static let maxContactPages = 50

  func saveSettings(_ settings: AccountSettings) async throws {
    try await user.setData(
      ["settings": FirestoreValues.document(settings.fields)], merge: true)
  }

  func accountUpdates() -> AsyncStream<AccountState> {
    let key = UUID()
    // each state is whole, so one the model hasn't taken yet gives way to a newer one: taken
    // in turn, an older state would undo a change shown since until the newer one came.
    return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { [weak self] continuation in
      guard let backend = self else { return continuation.finish() }
      continuation.yield(backend.state)
      backend.continuations[key] = continuation
      continuation.onTermination = { [weak self] _ in
        Task { @MainActor [weak self] in self?.continuations[key] = nil }
      }
    }
  }

  var savedMail: SavedMailInfo { savedCopy.info }

  func syncSavedMail() async {
    _ = await savedCopy.sync()
  }

  func savedMailSettled() async -> Bool {
    await withTaskCancellationHandler {
      _ = await savedCopy.sync()
      return await savedCopy.settled()
    } onCancel: { [savedCopy] in
      Task { @MainActor in savedCopy.cancelRuns() }
    }
  }

  func setSavedMailDays(_ days: Int) async {
    await savedCopy.setDays(days)
  }

  func savedMailBytes() async -> Int64 {
    await store.bytes()
  }

  func savedSearchThreads() async -> [SavedSearchThread] {
    await savedCopy.ready()
    var found: [SavedSearchThread] = []
    for row in store.allRows {
      found.append(SavedSearchThread(summary: row, saved: await savedCopy.body(row.id)?.search))
    }
    return found
  }

  private func stopFollowing() {
    closed = true
    savedCopy.stop()
    for listener in listeners { listener.remove() }
    listeners = []
    for continuation in continuations.values { continuation.finish() }
    continuations = [:]
  }

  func signOut(forced: Bool) async {
    stopFollowing()
    OwnAddresses.delete(uid: uid)
    keyVault.delete()
    keyCache.delete()
    decryptedStore.close()
    await store.clear()
    if !forced {
      UserDefaults.standard.removeObject(forKey: Self.forcedOutKey)
      await queueStore.delete()
      draftStore.delete()
    } else {
      UserDefaults.standard.set(uid, forKey: Self.forcedOutKey)
      draftStore.close()
    }
    await auth.signOut(uid: uid)
    await Self.clearDevice(keepRetags: forced)
  }

  /// where the account last signed out by lost Gmail access is named, whose unsent work (queued
  /// changes, drafts and their key) stays for its next sign-in.
  static let forcedOutKey = "signOut.forcedUid"

  /// clear what a sign-out cut short may have left, as Android's `clearLeftovers` at a launch
  /// signed out: every account's saved mail, opened encrypted mail, key caches, keys and own
  /// addresses, and what ``clearDevice()`` clears; queued changes and drafts but those of the
  /// account last signed out by lost Gmail access.
  static func clearLeftovers() async {
    let keep = UserDefaults.standard.string(forKey: forcedOutKey)
    let folders = [MailStore.root, DecryptedStore.root]
    await Task.detached {
      for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }.value
    FileKeyCache.deleteAll()
    KeychainVault.deleteAll()
    KeychainVault.deleteAll(service: DecryptedStore.keyService)
    OwnAddresses.deleteAll()
    QueueStore.dropOthers(keeping: keep)
    DraftStore.dropOthers(keeping: keep)
    await clearDevice(keepRetags: keep != nil)
  }

  /// clear what isn't kept per account, as Android's sign-out does.
  ///
  /// that is recent searches, the snooze time the notification's button names, the send-as
  /// addresses kept for the composer, Firestore's offline cache, the web and URL caches, and opened
  /// attachments and other temporary files. With `keepRetags`, the label renames the todos' tags
  /// haven't followed yet stay.
  static func clearDevice(keepRetags: Bool = false) async {
    let defaults = UserDefaults.standard
    let keys = ["recentSearches", "push.snoozeAt", MailModel.pendingRetagsKey, Sending.sendAsKey]
    for key in keys where !(keepRetags && key == MailModel.pendingRetagsKey) {
      defaults.removeObject(forKey: key)
    }
    URLCache.shared.removeAllCachedResponses()
    await WKWebsiteDataStore.default().removeData(
      ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    await Task.detached {
      let files = FileManager.default
      try? files.removeItem(at: MailModel.attachmentsFolder)
      for item
        in (try? files.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil))
        ?? []
      {
        try? files.removeItem(at: item)
      }
    }.value
    // a terminated instance can't be used again; `Firestore.firestore()` makes a fresh one.
    let firestore = Firestore.firestore()
    try? await firestore.terminate()
    try? await firestore.clearPersistence()
  }

  func deleteAccount() async throws {
    try await auth.deleteAccount()
  }

  func clearDeletedAccount() async {
    stopFollowing()
    OwnAddresses.delete(uid: uid)
    keyVault.delete()
    keyCache.delete()
    decryptedStore.close()
    await store.clear()
    UserDefaults.standard.removeObject(forKey: Self.forcedOutKey)
    await queueStore.delete()
    draftStore.delete()
    await auth.signOut(uid: uid)
    await Self.clearDevice()
  }
}
