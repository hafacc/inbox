#if DEBUG
  import Foundation
  import InboxCore

  /// made-up mail kept in memory, for the simulator and App Store screenshots.
  ///
  /// the simulator can't run Google sign-in. It is the same `MailBackend` the signed-in app uses,
  /// with every action working on the demo's own copy, its messages in Gmail's shape and read by
  /// the same rules. Debug builds only.
  @MainActor
  final class DemoBackend: MailBackend {
    /// one demo thread: its Gmail messages, oldest first.
    struct StoredThread {
      /// thread id.
      var id: String
      /// its messages, oldest first.
      var messages: [GmailMessage]

      /// the union of its messages' labels.
      var labelIds: Set<String> { Set(messages.flatMap { $0.labelIds ?? [] }) }

      /// the thread as Gmail returns it.
      var gmail: GmailThread {
        let historyId = messages.compactMap(\.historyId).max {
          Wake.compareHistoryIds($0, $1) < 0
        }
        return GmailThread(id: id, historyId: historyId, messages: messages)
      }
    }

    let email = DemoMail.accountEmail
    let accountId = "demo"
    weak var decrypter: (any MailDecrypting)?
    let keyVault: any KeyVault
    let keyCache: any KeyCacheStore = MemoryKeyCache()
    let decryptedStore = DecryptedStore(account: nil)
    let queueStore: QueueStore
    let draftStore = DraftStore(account: nil)
    var onSavedMailChange: (@MainActor (_ listsChanged: Bool) -> Void)?
    var onConnection: (@MainActor (ConnectionEvent) -> Void)?
    // whether the demo plays a phone with no connection, answering from the threads it saved.
    private let offline: Bool
    private var savedDays = OfflineSet.defaultDays
    private let pgp: DemoPgp?
    private var raw: [String: [UInt8]] = [:]
    private var stored: [String: StoredThread]
    private var gmailLabels: [MailLabel]
    private var demoFilters: [GmailFilter]
    private var state: AccountState
    private var drafts: [String: Draft]
    private let history: [ScannedRecord]
    private var continuations: [UUID: AsyncStream<AccountState>.Continuation] = [:]
    private var admin: Bool?
    private var adminContinuations: [UUID: AsyncStream<Bool>.Continuation] = [:]
    /// every MIME message saved as a draft, in order.
    private(set) var savedMimes: [String] = []
    private var nextId = 1

    /// the demo's mail, made relative to `now`, its encrypted mail starting as `pgpState`; with
    /// `offline`, on a phone with no connection; the admin claim as `admin`, nil holding it back
    /// until ``reportAdmin(_:)``.
    init(
      now: Date = Date(), pgpState: DemoPgpState = .unlocked, offline: Bool = false,
      admin: Bool? = true
    ) {
      self.offline = offline
      self.admin = admin
      // offline, two threads marked done earlier wait to be sent.
      queueStore = QueueStore(
        account: nil,
        held: QueuedWork(
          changes: offline
            ? ["t-build", "t-dentist"].enumerated().map { index, threadId in
              LabelChange(
                id: threadId, seq: index + 1, threadId: threadId, add: [],
                remove: [SystemLabel.inbox])
            } : []))
      // a week, so the offline demo has archived mail it didn't save.
      if offline { savedDays = 7 }
      let mail = DemoMail(now: now)
      stored = Dictionary(uniqueKeysWithValues: mail.threads.map { ($0.id, $0) })
      gmailLabels = mail.labels
      demoFilters = mail.filters
      state = mail.account
      drafts = mail.drafts.mapValues { draft in
        var draft = draft
        draft.messageId = draft.messageId ?? "message-\(draft.draftId ?? "")"
        return draft
      }
      history = mail.history
      state.profileLoaded = true
      state.outboxLoaded = true
      state.todosLoaded = true
      state.hafaAddress = DemoPgp.hafaAddress
      state.addressActive = true
      state.addressSetup = SetupState(status: "active", errorCode: nil, updatedAt: now.epochMs)
      state.displayName = DemoMail.me.name
      state.settings.sendAsDefault = DemoPgp.hafaAddress
      // with encryption off the account has no key, but the lookups still find the others'.
      pgp = DemoPgp(now: now)
      keyVault = MemoryVault(key: pgpState == .unlocked ? pgp?.account.privateKey : nil)
      if let pgp, pgpState != .off {
        state.pgp = pgp.record
        stored[pgp.thread.id] = pgp.thread
        stored[pgp.replyThread.id] = pgp.replyThread
        raw = pgp.raw
      }
    }

    // the demo shows encryption, as an admin's account does, unless made with another claim.
    func adminUpdates() -> AsyncStream<Bool> {
      let key = UUID()
      return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { [weak self] continuation in
        guard let backend = self else { return continuation.finish() }
        if let admin = backend.admin { continuation.yield(admin) }
        backend.adminContinuations[key] = continuation
        continuation.onTermination = { [weak self] _ in
          Task { @MainActor [weak self] in self?.adminContinuations[key] = nil }
        }
      }
    }

    /// report the admin claim as `admin` from now on, as a refreshed ID token does.
    func reportAdmin(_ admin: Bool) {
      self.admin = admin
      for continuation in adminContinuations.values { continuation.yield(admin) }
    }

    func lookupKey(_ address: String) async -> KeyAnswer {
      try? await Task.sleep(for: .milliseconds(300))
      return pgp?.directory[PlainAddress.addressKey(address)].map { .found($0, .wkd) } ?? .none
    }

    func rawMessage(id: String) async throws -> [UInt8] {
      guard let bytes = raw[id] else { throw URLError(.fileDoesNotExist) }
      return bytes
    }

    func writePgp(_ record: PgpRecord?) async throws {
      state.pgp = record
      publish()
    }

    private func newId(_ prefix: String) -> String {
      nextId += 1
      return "\(prefix)\(nextId)"
    }

    private func publish() {
      for continuation in continuations.values {
        continuation.yield(state)
      }
    }

    private func summary(_ thread: StoredThread) -> ThreadSummary? {
      GmailReading.summary(thread.gmail)
    }

    private func newestFirst(_ threads: [StoredThread]) -> [ThreadSummary] {
      threads.compactMap(summary).sorted { $0.lastDate > $1.lastDate }
    }

    func labels() async throws -> [MailLabel] { gmailLabels }

    func draftThreadCount() async throws -> Int {
      stored.values.filter { carries($0, [SystemLabel.draft]) }.count
    }

    // whether a thread carries every one of `labelIds`, and neither spam nor trash.
    private func carries(_ thread: StoredThread, _ labelIds: [String]) -> Bool {
      let labels = thread.labelIds
      return labelIds.allSatisfy(labels.contains) && !labels.contains(SystemLabel.spam)
        && !labels.contains(SystemLabel.trash)
    }

    private func matches(_ thread: StoredThread, _ view: MailView) -> Bool {
      let labels = thread.labelIds
      let gone = labels.contains(SystemLabel.spam) || labels.contains(SystemLabel.trash)
      let received = thread.messages.contains { message in
        let own = message.labelIds ?? []
        return !own.contains(SystemLabel.draft) && !own.contains(SystemLabel.sent)
      }
      switch view {
      case .inbox: return labels.contains(SystemLabel.inbox) && !gone
      case .done: return !labels.contains(SystemLabel.inbox) && !gone && received
      case .sent: return labels.contains(SystemLabel.sent) && !gone
      case .drafts: return labels.contains(SystemLabel.draft) && !gone
      case .spam: return labels.contains(SystemLabel.spam)
      case .label(let id): return labels.contains(id) && !gone
      case .search(let query):
        let anywhere = SearchScopeRules.searchScope(query).includeSpamTrash
        return (anywhere || !gone)
          && DemoSearch.matches(thread, query: query, labels: gmailLabels)
      case .snoozed, .todos, .outbox: return false
      }
    }

    func threads(in view: MailView, pageToken: String?) async throws -> ThreadPage {
      try await Task.sleep(for: .milliseconds(150))
      if offline {
        onConnection?(.unanswered)
        if case .search = view { throw URLError(.notConnectedToInternet) }
      }
      let saved = savedIds
      return ThreadPage(
        threads: newestFirst(
          stored.values.filter { matches($0, view) && (!offline || saved.contains($0.id)) }),
        nextPageToken: nil)
    }

    // the threads the demo's saved copy keeps, by InboxCore's `OfflineSet`.
    private var savedIds: Set<String> {
      let nowMs = Date().epochMs
      let snoozed = Set(
        state.snoozes.filter { _, doc in (doc.snoozeDoc().snoozeUntil ?? 0) > nowMs }.keys)
      let threads = stored.values.map { SavedThread($0.gmail, openedAt: nil).setThread($0.id) }
      return Set(
        OfflineSet.offlinePlan(threads, snoozed: snoozed, days: savedDays, now: nowMs).keep)
    }

    var savedMail: SavedMailInfo {
      SavedMailInfo(count: savedIds.count, days: savedDays, filled: true, loaded: true)
    }

    func isOffline(_ error: Error) -> Bool {
      ConnectionErrors.isOffline(error)
    }

    func savedThreads(in view: MailView) async -> ThreadPage? { nil }

    func savedBundleThreads(labelId: String) async -> ThreadPage? { nil }

    func gmailPausedUntil() async -> Int64 { 0 }

    func syncSavedMail() async {}

    func savedMailSettled() async -> Bool { true }

    func setSavedMailDays(_ days: Int) async {
      savedDays = OfflineSet.offlineDays(Double(days))
      onSavedMailChange?(false)
    }

    func savedMailBytes() async -> Int64 {
      let saved = savedIds
      return stored.values.filter { saved.contains($0.id) }.reduce(0) { total, thread in
        total + Int64((try? JSONEncoder().encode(thread.gmail))?.count ?? 0)
      }
    }

    func savedSearchThreads() async -> [SavedSearchThread] {
      let saved = savedIds
      return stored.values.filter { saved.contains($0.id) }.compactMap { thread in
        summary(thread).map { summary in
          SavedSearchThread(
            summary: summary,
            saved: GmailReading.savedText(thread.messages.map(GmailReading.message)))
        }
      }
    }

    // the demo leaves nothing out: the inbox's rows take each thread once.
    func inboxThreads(query: String, pageToken: String?) async throws -> ThreadPage {
      try await threads(in: .inbox, pageToken: pageToken)
    }

    // pages as Gmail's do, the token the offset of the page's first thread.
    func bundleThreads(labelId: String, pageToken: String?, priority: CallPriority) async throws
      -> ThreadPage
    {
      try await Task.sleep(for: .milliseconds(pageToken == nil ? 0 : 400))
      if offline { throw URLError(.notConnectedToInternet) }
      let all = newestFirst(stored.values.filter { carries($0, [SystemLabel.inbox, labelId]) })
      let start = pageToken.flatMap(Int.init) ?? 0
      let end = min(all.count, start + (pageToken == nil ? Bundles.firstPage : Bundles.pageSize))
      return ThreadPage(
        threads: Array(all[min(start, end)..<end]), nextPageToken: end < all.count ? "\(end)" : nil)
    }

    func threadStubs(labelIds: [String], limit: Int) async throws -> [GmailThreadStub] {
      newestFirst(stored.values.filter { carries($0, labelIds) }).prefix(limit).map {
        GmailThreadStub(id: $0.id)
      }
    }

    func summaries(ids: [String], priority: CallPriority) async throws -> [ThreadSummary] {
      ids.compactMap { stored[$0] }.compactMap(summary)
    }

    func thread(id: String) async throws -> MailThread {
      guard let thread = stored[id] else { throw URLError(.fileDoesNotExist) }
      if offline && !savedIds.contains(id) {
        onConnection?(.unanswered)
        throw URLError(.notConnectedToInternet)
      }
      let messages =
        try await decrypter?.messages(of: thread.gmail)
        ?? thread.messages.map(GmailReading.message)
      return MailThread(
        id: id, subject: messages.first?.subject ?? "", labelIds: thread.labelIds,
        messages: messages)
    }

    func savedThread(id: String) async -> MailThread? {
      guard savedIds.contains(id), let thread = stored[id] else { return nil }
      let messages =
        (try? await decrypter?.messages(of: thread.gmail))
        ?? thread.messages.map(GmailReading.message)
      return MailThread(
        id: id, subject: messages.first?.subject ?? "", labelIds: thread.labelIds,
        messages: messages)
    }

    func messageHeaders(threadId: String, priority: CallPriority) async throws -> [GmailMessage] {
      guard let thread = stored[threadId] else { throw URLError(.fileDoesNotExist) }
      return thread.messages
    }

    func messageRecipients(threadId: String, messageId: String) async throws
      -> ReplyParticipants
    {
      guard let message = stored[threadId]?.messages.first(where: { $0.id == messageId }) else {
        throw URLError(.fileDoesNotExist)
      }
      return Compose.replyParticipants(message)
    }

    // the encrypted mail search finds the demo's encrypted messages; others find none.
    func messagePage(query: String, pageToken: String?, priority: CallPriority) async throws
      -> GmailMessageList
    {
      guard query.contains(Pgp.encryptedMailQuery) else { return GmailMessageList() }
      let found = stored.values.flatMap(\.messages).filter { raw[$0.id] != nil }
        .sorted { ($0.receivedAt ?? 0) > ($1.receivedAt ?? 0) }
      return GmailMessageList(
        messages: found.map { GmailMessageStub(id: $0.id, threadId: $0.threadId) })
    }

    func threadIds(matching query: String, limit: Int) async throws -> (ids: [String], more: Bool) {
      let found = newestFirst(stored.values.filter { matches($0, .search(query)) }).map(\.id)
      return (Array(found.prefix(limit)), found.count > limit)
    }

    func createFilter(_ filter: GmailFilter) async throws -> String? {
      let id = newId("filter")
      demoFilters.append(GmailFilter(id: id, criteria: filter.criteria, action: filter.action))
      return id
    }

    func filters() async throws -> [GmailFilter] { demoFilters }

    func deleteFilter(id: String) async throws {
      demoFilters.removeAll { $0.id == id }
    }

    func createLabel(name: String, color: LabelColorInput?) async throws -> String {
      if let existing = gmailLabels.first(where: { $0.name.lowercased() == name.lowercased() }) {
        return existing.id
      }
      let id = newId("Label")
      gmailLabels.append(
        MailLabel(
          id: id, name: name, isSystem: false, color: color?.backgroundColor, sidebar: true,
          bundle: true, icon: nil, visibility: "labelShow"))
      return id
    }

    func updateLabel(id: String, name: String?, color: LabelColorInput?) async throws {
      guard let index = gmailLabels.firstIndex(where: { $0.id == id }) else { return }
      if let name { gmailLabels[index].name = name }
      if let color { gmailLabels[index].color = color.backgroundColor }
    }

    func saveLabelPrefs(labelId: String, patch: [String: JSONValue]) async throws {
      var fields: [String: JSONValue] = [:]
      if case .object(let stored) = state.labelPrefs[labelId] { fields = stored }
      fields.merge(patch) { _, new in new }
      state.labelPrefs[labelId] = .object(fields)
      publish()
    }

    func deleteLabelPrefs(labelId: String) async throws {
      state.labelPrefs[labelId] = nil
      publish()
    }

    func forwardingAddresses() async -> [String] { [] }

    func attachment(messageId: String, attachmentId: String) async throws -> String {
      throw URLError(.fileDoesNotExist)
    }

    // the demo's calendar holds nothing, so invites are answered by mail.
    func calendarEvent(iCalUID: String, occurrenceStart: Int64?) async throws
      -> GoogleCalendarEvent?
    { nil }

    // one made-up event at the same time, so the invite shows what it overlaps.
    func overlapping(start: Int64, end: Int64, exceptICalUID: String?) async throws
      -> [GoogleCalendarEvent]
    {
      [GoogleCalendarEvent(id: "demo-busy", summary: "Team standup")]
    }

    func respond(to event: GoogleCalendarEvent, status: String) async throws
      -> GoogleCalendarEvent
    { event }

    func unsubscribeOneClick(messageId: String, url: String, post: String) async -> OneClickResult {
      try? await Task.sleep(for: .milliseconds(600))
      return .unsubscribed
    }

    func setImageSender(_ address: String, always: Bool) async throws {
      let key = PlainAddress.addressKey(address)
      if always {
        state.settings.imageSenders.insert(key)
      } else {
        state.settings.imageSenders.remove(key)
      }
      publish()
    }

    func modify(threadId: String, add: [String], remove: [String]) async throws {
      if offline {
        onConnection?(.unanswered)
        throw URLError(.notConnectedToInternet)
      }
      guard var thread = stored[threadId] else { return }
      for index in thread.messages.indices {
        var labels = Set(thread.messages[index].labelIds ?? [])
        labels.formUnion(add.filter { $0 != SystemLabel.unread })
        labels.subtract(remove)
        thread.messages[index].labelIds = labels.sorted()
      }
      if add.contains(SystemLabel.unread), let last = thread.messages.indices.last {
        let labels = thread.messages[last].labelIds ?? []
        thread.messages[last].labelIds = labels + [SystemLabel.unread]
      }
      stored[threadId] = thread
    }

    func setSnooze(threadId: String, until: String?, watermark: String?) async throws {
      state.snoozes[threadId] = until.map {
        ThreadSnoozeDoc(snoozeUntil: $0, snoozeWatermark: watermark)
      }
      publish()
    }

    func saveTodo(_ todo: Todo) async throws {
      state.todos.removeAll { $0.id == todo.id }
      if !todo.deleted { state.todos.append(todo) }
      publish()
    }

    func saveEmailTodo(_ todo: EmailTodo) async throws {
      state.emailTodos[todo.threadId] = todo.deleted ? nil : todo
      publish()
    }

    func todo(id: String) async throws -> Todo? {
      state.todos.first { $0.id == id }
    }

    func serverTodos() async throws -> (todos: [Todo], emailTodos: [EmailTodo]) {
      (state.todos, Array(state.emailTodos.values))
    }

    func history(startHistoryId: String, pageToken: String?) async throws -> HistoryPage {
      HistoryPage(
        records: history.filter { Wake.compareHistoryIds($0.id, startHistoryId) > 0 },
        nextPageToken: nil)
    }

    func saveTagUses(_ change: TagRecordChange, at time: Int64) async throws {
      state.tagUses = Tags.withTagRecord(state.tagUses, change: change, now: time)
    }

    func saveStats(_ kind: StatsKind, _ change: StatsChange) async throws {
      switch kind {
      case .snooze: state.snoozeStats = change.next
      case .send: state.sendStats = change.next
      }
    }

    // a draft (or, sent, a message) as Gmail would hold it, its parts built as the composer's.
    private func message(_ draft: Draft, id: String, isDraft: Bool) -> GmailMessage {
      let parts = Compose.bodyParts(draft.body, signature: draft.signature, quote: draft.quote)
      let message = DemoMessage(
        id: id, from: draft.from ?? DemoMail.me, to: draft.to, cc: draft.cc, date: Date(),
        subject: draft.subject, text: parts.text, html: parts.html, unread: false,
        draft: isDraft, labels: nil, historyId: newId("10"))
      let labels: Set<String> = isDraft ? [SystemLabel.draft] : [SystemLabel.sent]
      return DemoMail.gmailMessage(message, threadId: draft.threadId ?? "", labels: labels)
    }

    // an encrypted message is kept as its text, so it opens as a signed-in account's would.
    private func message(_ draft: Draft, id: String, isDraft: Bool, mime: String) -> GmailMessage {
      guard mime.contains("multipart/encrypted") else {
        return message(draft, id: id, isDraft: isDraft)
      }
      raw[id] = Array(mime.utf8)
      return DemoPgp.encryptedMessage(
        id: id, threadId: draft.threadId ?? "", mime: mime,
        labels: isDraft ? [SystemLabel.draft] : [SystemLabel.sent], date: Date())
    }

    func saveDraft(_ draft: Draft, draftId: String?, mime: String) async throws -> GmailDraftRef {
      try await Task.sleep(for: .milliseconds(200))
      savedMimes.append(mime)
      let draftId = draftId.flatMap { drafts[$0] == nil ? nil : $0 } ?? newId("draft")
      let threadId = draft.threadId ?? drafts[draftId]?.threadId ?? "thread-\(draftId)"
      var saved = draft
      saved.draftId = draftId
      saved.threadId = threadId
      saved.messageId = "message-\(draftId)-\(newId("v"))"
      if let old = drafts[draftId]?.messageId {
        stored[threadId]?.messages.removeAll { $0.id == old }
      }
      drafts[draftId] = saved
      let saving = message(saved, id: saved.messageId ?? "", isDraft: true, mime: mime)
      if var thread = stored[threadId] {
        thread.messages.append(saving)
        stored[threadId] = thread
      } else {
        stored[threadId] = StoredThread(id: threadId, messages: [saving])
      }
      return GmailDraftRef(draftId: draftId, messageId: saved.messageId ?? "", threadId: threadId)
    }

    func deleteDraft(id: String) async throws {
      guard let draft = drafts.removeValue(forKey: id), let threadId = draft.threadId else {
        return
      }
      stored[threadId]?.messages.removeAll { $0.id == draft.messageId }
      if stored[threadId]?.messages.isEmpty == true { stored[threadId] = nil }
    }

    func draft(id: String) async throws -> Draft {
      guard var draft = drafts[id] else { throw GoogleAPIError(status: 404, message: "Not Found") }
      // as Gmail's: only a reply belongs to a thread.
      draft.draftThreadId = draft.threadId
      if draft.inReplyTo == nil { draft.threadId = nil }
      return draft
    }

    func draftPage(pageToken: String?) async throws -> (refs: [GmailDraftRef], next: String?) {
      let refs = drafts.values.sorted { $0.messageId ?? "" > $1.messageId ?? "" }.map { draft in
        GmailDraftRef(
          draftId: draft.draftId ?? "", messageId: draft.messageId ?? "",
          threadId: draft.threadId ?? "")
      }
      return (refs, nil)
    }

    func draftHeaders(id: String) async throws -> (messageId: String, headers: [HeaderLine]) {
      guard let draft = drafts[id] else { throw GoogleAPIError(status: 404, message: "Not Found") }
      let from = draft.from ?? Person(name: "", email: state.settings.sendAsDefault ?? email)
      var headers = [
        HeaderLine(name: "From", value: from.email),
        HeaderLine(name: "Subject", value: draft.subject),
        HeaderLine(
          name: "To",
          value: draft.to.map { $0.name.isEmpty ? $0.email : "\($0.name) <\($0.email)>" }
            .joined(separator: ", ")),
      ]
      if !draft.bcc.isEmpty {
        headers.append(
          HeaderLine(name: "Bcc", value: draft.bcc.map(\.email).joined(separator: ", ")))
      }
      return (draft.messageId ?? "", headers)
    }

    func setDraftBcc(id: String, bcc: [Person]) async throws {
      guard drafts[id] != nil else { throw GoogleAPIError(status: 404, message: "Not Found") }
      drafts[id]?.bcc = bcc
    }

    func sendDraft(id: String) async throws -> SentMessage {
      try await Task.sleep(for: .milliseconds(400))
      guard let draft = drafts.removeValue(forKey: id), let threadId = draft.threadId else {
        throw GoogleAPIError(status: 404, message: "Not Found")
      }
      let sentId = newId("sent")
      if var thread = stored[threadId] {
        let kept = thread.messages.first { $0.id == draft.messageId }
        thread.messages.removeAll { $0.id == draft.messageId }
        var sent = kept ?? message(draft, id: sentId, isDraft: false)
        sent.id = sentId
        sent.labelIds = [SystemLabel.sent]
        thread.messages.append(sent)
        stored[threadId] = thread
      }
      return SentMessage(messageId: sentId, threadId: threadId)
    }

    func sendAs() async -> [GmailSendAs] {
      [GmailSendAs(sendAsEmail: email, isPrimary: true, isDefault: false, verificationStatus: nil)]
    }

    // setup plays out as the server's would: pending, then active a few seconds later.
    func claimAddress(name: String) async throws {
      try await Task.sleep(for: .milliseconds(600))
      let address = AddressName.addressOf(name)
      state.hafaAddress = address
      state.addressActive = false
      state.addressSetup = SetupState(status: "pending", errorCode: nil, updatedAt: Date().epochMs)
      publish()
      Task {
        try? await Task.sleep(for: .seconds(4))
        state.addressActive = true
        state.addressSetup = SetupState(status: "active", errorCode: nil, updatedAt: Date().epochMs)
        publish()
      }
    }

    func formerAddress() async throws -> String? { nil }

    func checkAddress() async throws {
      try await Task.sleep(for: .milliseconds(600))
    }

    func addressErrorText(_ error: Error) -> String { "Something went wrong. Try again." }

    // the server's part, played here: a doc still waiting at its time is sent.
    func writeOutbox(
      id: String, draftId: String, from: String, sendAt: Int64, chosenAt: Int64?,
      threadId: String?
    ) {
      state.outbox.removeAll { $0.id == id }
      state.outbox.append(
        OutboxDoc(
          id: id, draftId: draftId, from: from, threadId: threadId, sendAt: sendAt,
          chosenAt: chosenAt))
      state.outbox.sort { $0.sendAt < $1.sendAt }
      publish()
      Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(max(0, sendAt - Date().epochMs) + 1_000))
        await self?.serverSend(id: id, draftId: draftId, sendAt: sendAt)
      }
    }

    private func serverSend(id: String, draftId: String, sendAt: Int64) async {
      guard
        let doc = state.outbox.first(where: { $0.id == id }), doc.status == .waiting,
        doc.draftId == draftId, doc.sendAt == sendAt
      else { return }
      setStatus(id, .sending)
      do {
        let sent = try await sendDraft(id: draftId)
        recordSent(id, sent)
      } catch {
        setStatus(id, .failed, error: "The draft was deleted before it could go.")
      }
    }

    private func setStatus(_ id: String, _ status: OutboxStatus, error: String? = nil) {
      guard let index = state.outbox.firstIndex(where: { $0.id == id }) else { return }
      state.outbox[index].status = status
      if let error {
        state.outbox[index].errorCode = "draft-missing"
        state.outbox[index].errorMessage = error
      }
      publish()
    }

    private func recordSent(_ id: String, _ sent: SentMessage) {
      guard let index = state.outbox.firstIndex(where: { $0.id == id }) else { return }
      state.outbox[index].status = .sent
      state.outbox[index].sentAt = Date().epochMs
      state.outbox[index].threadId = sent.threadId
      publish()
    }

    func deleteOutbox(id: String) {
      state.outbox.removeAll { $0.id == id }
      publish()
    }

    func claimDirect(
      id: String, draftId: String, claim: DeviceClaim,
      mayClaim: @escaping @Sendable (DirectSendDoc?) -> Bool
    ) async throws -> Bool {
      let doc = state.outbox.first { $0.id == id }
      let stored = doc.map {
        DirectSendDoc(
          status: $0.status.rawValue, sendAt: $0.sendAt, fields: DirectSend.clientOutboxFields)
      }
      guard doc?.draftId == draftId, mayClaim(stored) else { return false }
      setStatus(id, .sending)
      return true
    }

    func recordDirectSent(id: String, sent: SentMessage, deviceClaim: String) {
      recordSent(id, sent)
    }

    func recordDirectRefused(id: String, message: String, deviceClaim: String) {
      guard let index = state.outbox.firstIndex(where: { $0.id == id }) else { return }
      state.outbox[index].status = .failed
      state.outbox[index].errorCode = "rejected"
      state.outbox[index].errorMessage = message
      publish()
    }

    func allContacts() async throws -> [Contact] {
      DemoMail.contacts.enumerated().map { index, person in
        Contact(
          resourceName: "people/c\(index)", name: person.name, emails: [person.email],
          other: index >= 10, photoUrl: nil)
      }
    }

    func savedContacts() async -> [Contact] { [] }

    func saveSettings(_ settings: AccountSettings) async throws {
      state.settings = settings
      publish()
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

    func signOut(forced: Bool) async {
      for continuation in continuations.values { continuation.finish() }
      continuations = [:]
      for continuation in adminContinuations.values { continuation.finish() }
      adminContinuations = [:]
    }

    func deleteAccount() async throws {}

    func clearDeletedAccount() async {
      await signOut(forced: false)
    }
  }

  /// search over the demo's mail, standing in for Gmail's: InboxCore's `OfflineSearch` over each
  /// thread's whole text, as the device would search mail it saved.
  enum DemoSearch {
    /// whether a demo thread matches the Gmail query `query`, given the account's labels.
    static func matches(
      _ thread: DemoBackend.StoredThread, query: String, labels: [MailLabel]
    ) -> Bool {
      let messages = thread.messages.map(GmailReading.message)
      guard let summary = GmailReading.summary(thread.gmail) else { return false }
      let offline = OfflineThread(
        subject: summary.subject, snippet: summary.snippet,
        senders: summary.senders.map { SearchPerson(name: $0.name, email: $0.email) },
        labelIds: summary.labelIds.sorted(), unread: summary.unread,
        saved: GmailReading.savedText(messages))
      let parsed = Search.parseQuery(query, cursor: nil)
      return OfflineSearch.matchesOffline(
        offline, chips: parsed.chips, terms: OfflineSearch.freeTerms(parsed.free),
        labels: labels.map { NamedLabel(id: $0.id, name: $0.name) })
    }
  }
#endif
