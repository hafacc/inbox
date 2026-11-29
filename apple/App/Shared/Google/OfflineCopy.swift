import Foundation
import InboxCore

/// the device's saved copy of mail for reading offline (design.md, "Offline").
///
/// as Android's `OfflineCopy`, it knows which threads are saved with their bodies, kept in step
/// with Gmail's history from a history id kept across launches, or rebuilt in full when it has none
/// or Gmail no longer knows it. Which threads stay is InboxCore's `OfflineSet`, how a sync runs
/// `OfflineSync`, and what history means `HistoryApply`.
///
/// The first fill waits for a network that isn't metered; later rebuilds and syncs run on any.
/// Rows and bodies go to the `MailStore`; encrypted messages are decrypted as they are saved, when
/// this device can, so they open offline too.
@MainActor
final class OfflineCopy {
  private let gmail: GmailClient
  /// where rows, bodies and records are kept.
  let store: MailStore
  /// threads whose snooze is still ahead, which are kept as the inbox is.
  var snoozed: () -> Set<String> = { [] }
  /// opens encrypted messages as threads are saved, so the decrypted store holds them.
  weak var decrypter: (any MailDecrypting)?
  /// drops threads' decrypted messages when they leave the copy.
  var dropDecrypted: ([String]) -> Void = { _ in }
  /// runs when the copy changes, with `true` when lists built from it may show more.
  var onChange: (Bool) -> Void = { _ in }

  private var loading: Task<Void, Never>?
  private var rebuilding: Task<Void, Never>?
  private var syncing: Task<Bool, Never>?
  private var rebuildWanted = false
  // gmail no longer knows the saved history id; only a whole rebuild replaces it.
  private var expired = false
  // whether the last sync or rebuild came back whole.
  private var lastWhole = false
  private var loaded = false
  // set once the session stopped: no sync or rebuild starts after.
  private var stopped = false
  private var networkKey: UUID?
  private let now: () -> Int64

  // threads read whole at once; each batch is saved before the next, so a fill cut short keeps
  // them.
  private static let batch = 25
  private static let readsAtOnce = 4
  private static let historyPage = 500
  private static let listPage = 500
  private static let historyTypes = [
    "messageAdded", "messageDeleted", "labelAdded", "labelRemoved",
  ]
  private static let hidden: Set<String> = [SystemLabel.spam, SystemLabel.trash]

  /// a copy reading Gmail through `gmail` and keeping it in `store`.
  init(gmail: GmailClient, store: MailStore, now: @escaping () -> Int64 = { Date().epochMs }) {
    self.gmail = gmail
    self.store = store
    self.now = now
    loading = Task { [weak self] in
      await store.load()
      self?.loaded = true
      self?.onChange(false)
    }
    networkKey = NetworkWatch.shared.observe { [weak self] network in
      guard let self, network.unmetered, !self.filled else { return }
      Task { _ = await self.sync() }
    }
  }

  /// wait for the saved records to be read.
  func ready() async {
    await loading?.value
  }

  /// what Settings shows.
  var info: SavedMailInfo {
    SavedMailInfo(
      count: store.records.count, days: store.state.days, filled: store.state.filled,
      loaded: loaded)
  }

  /// whether a whole rebuild filled the copy, so the inbox's lists come from it.
  var filled: Bool { store.state.filled }

  /// every saved thread's id.
  var savedIds: Set<String> { Set(store.records.keys) }

  /// whether `id` is saved with its body.
  func isSaved(_ id: String) -> Bool { store.records[id] != nil }

  /// every saved thread carrying all of `labels`, with its row.
  func savedRows(_ labels: [String]) -> [ThreadSummary] {
    store.records.compactMap { id, saved in
      let own = Set(saved.labelIds)
      return labels.allSatisfy(own.contains) ? store.row(id) : nil
    }
  }

  /// a saved thread's body.
  func body(_ id: String) async -> SavedBody? {
    if isSaved(id) { await store.body(id) } else { nil }
  }

  /// save threads read whole elsewhere (an opened thread) with their rows and bodies;
  /// `opened` counts them as opened now.
  func noteRead(_ threads: [GmailThread], opened: Bool) async {
    await ready()
    await save(threads, opened: opened)
  }

  /// count a saved thread as opened now, so it stays saved as recently opened.
  func noteOpened(_ id: String) {
    guard var saved = store.records[id] else { return }
    saved.openedAt = now()
    store.putRecords([id: saved])
  }

  /// apply a label change Gmail took from this device to the saved thread, so lists built from
  /// the copy show it before history brings it.
  func noteModified(_ id: String, add: [String], remove: [String]) async {
    guard let saved = store.records[id] else { return }
    let messages = saved.messages.map { message in
      SavedThreadMessage(
        id: message.id,
        labelIds: OfflineQueue.applyChange(message.labelIds, add: add, remove: remove))
    }
    await relabel([id: messages])
  }

  /// change how many days of mail are saved; more fetch the older mail, fewer drop it.
  func setDays(_ value: Int) async {
    await ready()
    let next = OfflineSet.offlineDays(Double(value))
    guard next != store.state.days else { return }
    let more = next > store.state.days
    store.state.days = next
    onChange(false)
    if more {
      rebuildWanted = true
      _ = await sync()
    } else {
      await trim()
    }
  }

  /// bring the copy up to date.
  ///
  /// once filled, it reads history from the saved id and applies it; a rebuild it needs (the first
  /// fill, more days, or an id Gmail no longer knows) starts in the background. Returns whether
  /// history named any change.
  func sync() async -> Bool {
    guard !stopped else { return false }
    await ready()
    guard !stopped else { return false }
    let state = store.state
    let mode = OfflineSync.syncMode(historyId: state.historyId, filled: state.filled)
    if rebuilding == nil, rebuildWanted || expired || mode == .rebuild { startRebuild() }
    if mode == .rebuild || expired { return false }
    if let syncing { return await syncing.value }
    let run = Task { await incremental() }
    syncing = run
    let changed = await run.value
    syncing = nil
    return changed
  }

  /// wait for a running sync or rebuild; whether the copy is filled and the last one came back
  /// whole.
  func settled() async -> Bool {
    _ = await syncing?.value
    await rebuilding?.value
    return lastWhole && filled
  }

  /// cut short a running sync and rebuild, as a background refresh out of time does; the next
  /// sync starts them again.
  func cancelRuns() {
    rebuilding?.cancel()
    syncing?.cancel()
  }

  /// stop syncing, as sign-out does.
  func stop() {
    stopped = true
    cancelRuns()
    if let networkKey { NetworkWatch.shared.stopObserving(networkKey) }
    networkKey = nil
  }

  private func startRebuild() {
    if !filled && !NetworkWatch.shared.unmetered { return }
    rebuildWanted = false
    rebuilding = Task { [weak self] in
      await self?.rebuild()
      self?.rebuilding = nil
    }
  }

  // reads history and applies it; whether it named any change.
  private func incremental() async -> Bool {
    lastWhole = false
    guard let start = store.state.historyId else { return false }
    var records: [HistoryRecord] = []
    var reached: String?
    var read = HistoryRead.complete
    do {
      var pageToken: String?
      repeat {
        let page = try await gmail.listHistory(
          startHistoryId: start, pageToken: pageToken, maxResults: Self.historyPage,
          types: Self.historyTypes, priority: .background)
        records += (page.history ?? []).map(\.scanned.record)
        reached = page.historyId ?? reached
        pageToken = page.nextPageToken
      } while pageToken != nil
    } catch {
      read = (error as? GoogleAPIError)?.isNotFound == true ? .expired : .failed
    }
    switch OfflineSync.afterHistory(read) {
    case .stop: return false
    case .rebuild:
      expired = true
      if rebuilding == nil { startRebuild() }
      return false
    case .apply: break
    }
    let saved = store.records
    let changes = HistoryApply.applyHistory(
      records, saved: { saved[$0]?.messages }, days: store.state.days)
    await relabel(changes.relabeled.filter { saved[$0.key] != nil }, through: reached)
    await forget(changes.removed)
    let addedRead = await readAdded(changes.added)
    let ordered = HistoryApply.readOrder(records, changes.fetch)
    let (checked, checkedWhole) = await encryptedAmong(changes.check)
    let retried = store.state.retry.filter { !ordered.contains($0) && !checked.contains($0) }
    let fetched = await self.read(ordered + checked + retried)
    await trim()
    settle(
      SyncRun(
        mode: .incremental, listed: true, read: addedRead && fetched && checkedWhole,
        reached: reached))
    let changed = !records.isEmpty
    if changed { onChange(true) }
    return changed
  }

  private func rebuild() async {
    lastWhole = false
    guard let reached = try? await gmail.getProfile(priority: .saving).historyId else { return }
    // thread id to the history id its list gave (none for a snoozed thread no list named).
    var listed: [(id: String, historyId: String?)] = []
    var listedIds: Set<String> = []
    var complete = true
    for (position, search) in OfflineSet.offlineQueries(days: store.state.days).enumerated() {
      let before = listed.count
      do {
        var pageToken: String?
        repeat {
          let page = try await gmail.listThreads(
            ThreadListOptions(query: search.query, pageToken: pageToken, maxResults: Self.listPage),
            priority: .saving)
          for stub in page.threads ?? [] where listedIds.insert(stub.id).inserted {
            listed.append((stub.id, stub.historyId))
          }
          pageToken = page.nextPageToken
          // past the cap the oldest threads would only be dropped again.
          if let cap = search.cap, listed.count - before >= cap { break }
        } while pageToken != nil
      } catch {
        complete = false
        break
      }
      if position == 0 {
        for id in snoozed().sorted() where listedIds.insert(id).inserted {
          listed.append((id, nil))
        }
      }
    }
    if Task.isCancelled { return }
    let records = store.records
    let wanted = listed.filter { entry in
      if let saved = records[entry.id] {
        entry.historyId.map { $0 != saved.historyId } ?? false
      } else {
        true
      }
    }.map(\.id)
    let read = await self.read(wanted, priority: .saving)
    if Task.isCancelled { return }
    if OfflineSync.dropsUnlisted(mode: .rebuild, listed: complete) {
      await settleUnlisted(listedIds, reached: reached)
    }
    await trim()
    settle(SyncRun(mode: .rebuild, listed: complete, read: read, reached: reached))
    if complete && read {
      expired = false
      onChange(true)
    }
  }

  // saved threads a whole rebuild didn't list are out of the inbox and not recent: those opened
  // lately stay without INBOX, the rest go. A thread read after the listing began (history id
  // past `reached`) may have arrived since, so it stays as read.
  private func settleUnlisted(_ listed: Set<String>, reached: String) async {
    let snoozed = snoozed()
    let at = now()
    let days = store.state.days
    var kept: [String: [SavedThreadMessage]] = [:]
    var dropped: [String] = []
    for (id, saved) in store.records {
      if listed.contains(id) || Self.newer(saved.historyId, than: reached) { continue }
      let messages = saved.messages.map { message in
        SavedThreadMessage(
          id: message.id, labelIds: message.labelIds.filter { $0 != SystemLabel.inbox })
      }
      let labels = HistoryApply.threadLabels(messages)
      // a whole listing names every thread with a draft and every recent and encrypted thread,
      // so this one is none of those now.
      let thread = OfflineSetThread(
        id: id, labelIds: labels.filter { $0 != SystemLabel.draft }, newestAt: 0,
        openedAt: saved.openedAt, encrypted: false)
      if OfflineSet.offlineTier(thread, snoozed: snoozed.contains(id), days: days, now: at)
        == nil
      {
        dropped.append(id)
      } else if labels.count != saved.labelIds.count {
        kept[id] = messages
      }
    }
    await relabel(kept)
    await drop(dropped)
  }

  // read threads whole, a batch at a time, saving each batch; whether every read came back. A
  // thread Gmail no longer has is forgotten; once the network is down the rest wait.
  private func read(_ ids: [String], priority: CallPriority = .background) async -> Bool {
    var complete = true
    var start = 0
    while start < ids.count {
      if Task.isCancelled { return false }
      let batch = Array(ids[start..<min(start + Self.batch, ids.count)])
      start += Self.batch
      let gmail = gmail
      let results = await Self.limited(batch) { id in
        try await gmail.getThread(id: id, full: true, priority: priority)
      }
      var retry = store.state.retry
      var threads: [GmailThread] = []
      var gone: [String] = []
      var offline = false
      for (id, result) in zip(batch, results) {
        switch result {
        case .success(let thread):
          threads.append(thread)
          retry.removeAll { $0 == id }
        case .failure(let error) where (error as? GoogleAPIError)?.isNotFound == true:
          gone.append(id)
          retry.removeAll { $0 == id }
        case .failure(let error) where ConnectionErrors.isOffline(error):
          complete = false
          offline = true
        case .failure:
          // gmail refused this one thread: the sync goes on without it and reads it next time.
          if !retry.contains(id) { retry.append(id) }
        }
      }
      if retry != store.state.retry { store.state.retry = retry }
      await save(threads, opened: false)
      await forget(gone)
      if offline { return false }
    }
    return complete
  }

  // read saved threads' new messages one by one and add them to their saved bodies (a message
  // never changes once sent, so the rest isn't read again); whether every read came back. A
  // thread whose message couldn't be read, or whose body isn't saved, is read whole at the next
  // sync.
  private func readAdded(_ added: [String: [String]]) async -> Bool {
    let wanted = added.sorted { $0.key < $1.key }.flatMap { threadId, ids in
      ids.map { (threadId: threadId, id: $0) }
    }
    if wanted.isEmpty { return true }
    let gmail = gmail
    let results = await Self.limited(wanted.map(\.id)) { id in
      try await gmail.getMessage(id: id, priority: .background)
    }
    var complete = true
    var read: [String: [GmailMessage]] = [:]
    var gone: Set<String> = []
    var whole: [String] = []
    for (entry, result) in zip(wanted, results) {
      switch result {
      case .success(let message): read[entry.threadId, default: []].append(message)
      case .failure(let error) where (error as? GoogleAPIError)?.isNotFound == true:
        gone.insert(entry.id)
      case .failure(let error):
        if !whole.contains(entry.threadId) { whole.append(entry.threadId) }
        if ConnectionErrors.isOffline(error) { complete = false }
      }
    }
    var emptied: [String] = []
    for threadId in added.keys.sorted() {
      guard let saved = store.records[threadId] else { continue }
      let messages = saved.messages.filter { !gone.contains($0.id) }
      if messages.isEmpty {
        emptied.append(threadId)
        continue
      }
      let fresh = read[threadId] ?? []
      if whole.contains(threadId) { continue }
      if !(await append(threadId, fresh, labels: messages)) { whole.append(threadId) }
    }
    await forget(emptied)
    let retry = store.state.retry + whole.filter { !store.state.retry.contains($0) }
    if retry != store.state.retry { store.state.retry = retry }
    return complete
  }

  // adds `messages` new to saved thread `threadId` to its body, row and record, `labels` being
  // every message's labels after; false when its body isn't saved.
  private func append(_ threadId: String, _ messages: [GmailMessage], labels: [SavedThreadMessage])
    async -> Bool
  {
    guard var body = await store.body(threadId), var saved = store.records[threadId] else {
      return false
    }
    var thread = body.thread
    var all = thread.messages ?? []
    for message in messages where !all.contains(where: { $0.id == message.id }) {
      all.append(message)
    }
    let byId = Dictionary(labels.map { ($0.id, $0.labelIds) }, uniquingKeysWith: { _, new in new })
    all = all.filter { byId[$0.id] != nil }.map { message in
      var relabeled = message
      relabeled.labelIds = byId[message.id]
      return relabeled
    }
    all.sort { ($0.receivedAt ?? 0) < ($1.receivedAt ?? 0) }
    thread.messages = all
    for message in messages {
      if let next = message.historyId, Self.newer(next, than: thread.historyId ?? "") {
        thread.historyId = next
      }
    }
    body = await Self.body(thread)
    guard await store.putBody(body) else { return false }
    await reveal(thread)
    if let row = GmailReading.summary(thread) { store.putRows([row]) }
    saved.historyId = thread.historyId ?? saved.historyId
    saved.messages = labels
    saved.newestAt = max(saved.newestAt, messages.map { $0.receivedAt ?? 0 }.max() ?? 0)
    saved.encrypted = saved.encrypted || messages.contains(where: Pgp.isEncryptedMessage)
    store.putRecords([threadId: saved])
    return true
  }

  // which of `ids` (threads not saved, with new mail) are encrypted and out of spam and trash,
  // read only as far as their headers; and whether every read came back.
  private func encryptedAmong(_ ids: [String]) async -> ([String], Bool) {
    let gmail = gmail
    let results = await Self.limited(ids) { id in
      try await gmail.getThread(id: id, full: false, priority: .background)
    }
    var encrypted: [String] = []
    var complete = true
    for (id, result) in zip(ids, results) {
      switch result {
      case .success(let thread):
        let messages = thread.messages ?? []
        let hidden = messages.contains { message in
          (message.labelIds ?? []).contains(where: Self.hidden.contains)
        }
        if !hidden && messages.contains(where: Pgp.isEncryptedMessage) { encrypted.append(id) }
      case .failure(let error) where (error as? GoogleAPIError)?.isNotFound == true: break
      case .failure: complete = false
      }
    }
    return (encrypted, complete)
  }

  // saves threads read whole: body, row and record, opening their encrypted messages.
  private func save(_ threads: [GmailThread], opened: Bool) async {
    guard !threads.isEmpty else { return }
    let at = now()
    var records: [String: SavedThread] = [:]
    var rows: [ThreadSummary] = []
    for thread in threads {
      // a history sync may have moved the saved record past this read while it was out.
      guard
        OfflineSync.replacesSaved(store.records[thread.id]?.historyId, read: thread.historyId ?? "")
      else {
        if opened, var saved = store.records[thread.id] {
          saved.openedAt = at
          records[thread.id] = saved
        }
        continue
      }
      guard await store.putBody(await Self.body(thread)) else { continue }
      await reveal(thread)
      if let row = GmailReading.summary(thread) { rows.append(row) }
      records[thread.id] = SavedThread(
        thread, openedAt: opened ? at : store.records[thread.id]?.openedAt)
    }
    store.putRows(rows)
    store.putRecords(records)
    onChange(false)
  }

  // opens an encrypted thread's messages so the decrypted store keeps them, when it can.
  private func reveal(_ thread: GmailThread) async {
    guard (thread.messages ?? []).contains(where: Pgp.isEncryptedMessage) else { return }
    _ = try? await decrypter?.messages(of: thread)
  }

  // sets saved threads' records, bodies and rows to new labels; a history sync passes the id it
  // reached, which the records then hold every change through, so a whole read from before it is
  // older.
  private func relabel(_ changes: [String: [SavedThreadMessage]], through reached: String? = nil)
    async
  {
    guard !changes.isEmpty else { return }
    var records: [String: SavedThread] = [:]
    var rows: [ThreadSummary] = []
    for (id, messages) in changes {
      guard var saved = store.records[id] else { continue }
      saved.messages = messages
      if let reached, Self.newer(reached, than: saved.historyId) { saved.historyId = reached }
      records[id] = saved
      guard var body = await store.body(id) else { continue }
      let byId = Dictionary(
        messages.map { ($0.id, $0.labelIds) }, uniquingKeysWith: { _, new in new })
      body.thread.messages = body.thread.messages?.map { message in
        var relabeled = message
        if let labels = byId[message.id] { relabeled.labelIds = labels }
        return relabeled
      }
      await store.putBody(body)
      if let row = GmailReading.summary(body.thread) { rows.append(row) }
    }
    store.putRecords(records)
    store.putRows(rows)
    onChange(false)
  }

  // drop what the plan no longer keeps.
  private func trim() async {
    let threads = store.records.map { id, saved in saved.setThread(id) }
    let plan = OfflineSet.offlinePlan(
      threads, snoozed: snoozed(), days: store.state.days, now: now())
    await drop(plan.drop)
  }

  // drop threads from the copy; their rows stay.
  private func drop(_ ids: [String]) async {
    guard !ids.isEmpty else { return }
    await store.drop(ids)
    dropDecrypted(ids)
    onChange(false)
  }

  // drop threads Gmail no longer has, rows and all.
  private func forget(_ ids: [String]) async {
    guard !ids.isEmpty else { return }
    await store.forget(ids)
    dropDecrypted(ids)
    onChange(true)
  }

  private func settle(_ run: SyncRun) {
    lastWhole = run.listed && run.read && run.reached != nil
    var state = store.state
    let before = SyncState(historyId: state.historyId, filled: state.filled)
    let after = OfflineSync.settledState(before, run: run)
    guard after != before else { return }
    state.historyId = after.historyId
    state.filled = after.filled
    store.state = state
    onChange(false)
  }

  // whether history id `historyId` is past `reached`; an empty one isn't.
  private static func newer(_ historyId: String, than reached: String) -> Bool {
    !historyId.isEmpty && (reached.isEmpty || Wake.compareHistoryIds(historyId, reached) > 0)
  }

  // a thread's body with its search text, built off the main thread.
  private static func body(_ thread: GmailThread) async -> SavedBody {
    await Task.detached {
      SavedBody(
        thread: thread,
        search: GmailReading.savedText((thread.messages ?? []).map(GmailReading.message)))
    }.value
  }

  // runs `work` over `items`, `readsAtOnce` at a time, each result in its item's place.
  private static func limited<Item: Sendable, Value: Sendable>(
    _ items: [Item], _ work: @escaping @Sendable (Item) async throws -> Value
  ) async -> [Result<Value, any Error>] {
    var results = [Result<Value, any Error>?](repeating: nil, count: items.count)
    await withTaskGroup(of: (Int, Result<Value, any Error>).self) { group in
      var next = 0
      func start() {
        let index = next
        let item = items[index]
        next += 1
        group.addTask {
          do {
            return (index, .success(try await work(item)))
          } catch {
            return (index, .failure(error))
          }
        }
      }
      while next < min(readsAtOnce, items.count) { start() }
      for await (index, result) in group {
        results[index] = result
        if next < items.count { start() }
      }
    }
    return results.map { $0 ?? .failure(CancellationError()) }
  }
}
