import Foundation
import InboxCore

/// what the saved copy knows of one saved thread besides its row and body, as Android's
/// `SavedThread`.
struct SavedThread: Codable, Hashable, Sendable {
  /// the thread's history id when it was read.
  var historyId: String
  /// its messages with their labels, oldest first.
  var messages: [SavedThreadMessage]
  /// its newest message's date, epoch milliseconds.
  var newestAt: Int64
  /// when it was last opened on this device, epoch milliseconds, or nil if never.
  var openedAt: Int64?
  /// whether any of its messages is encrypted, so it is kept at any age.
  var encrypted: Bool

  /// the union of its messages' labels.
  var labelIds: [String] { HistoryApply.threadLabels(messages) }

  /// the record of a thread read whole.
  init(_ thread: GmailThread, openedAt: Int64?) {
    let messages = thread.messages ?? []
    historyId = thread.historyId ?? ""
    self.messages = messages.map { SavedThreadMessage(id: $0.id, labelIds: $0.labelIds ?? []) }
    newestAt = messages.map { $0.receivedAt ?? 0 }.max() ?? 0
    self.openedAt = openedAt
    encrypted = messages.contains(where: Pgp.isEncryptedMessage)
  }

  /// it as the offline set's rules take it.
  func setThread(_ id: String) -> OfflineSetThread {
    OfflineSetThread(
      id: id, labelIds: labelIds, newestAt: newestAt, openedAt: openedAt, encrypted: encrypted)
  }
}

/// a saved thread's body: the thread as Gmail gave it whole, and what offline search looks in.
struct SavedBody: Codable, Sendable {
  /// the thread with every message's MIME tree.
  var thread: GmailThread
  /// its recipients, text and attachments, for searching offline.
  var search: SavedText
}

/// a list as last loaded from Gmail.
struct SavedList: Codable, Hashable, Sendable {
  /// its thread ids, newest first.
  var ids: [String]
  /// the next page's token; nil on the last.
  var nextPageToken: String?
}

/// the saved copy's own settings and progress.
struct SavedState: Codable, Hashable, Sendable {
  /// gmail's history id the copy is in step with.
  var historyId: String?
  /// whether a whole rebuild filled the copy.
  var filled = false
  /// days of mail saved besides the inbox.
  var days = OfflineSet.defaultDays
  /// threads whose read Gmail refused, read again at each sync until one works.
  var retry: [String] = []
}

/// the mail this device keeps for one account, as Android's `MailCache` over its Room database:
/// the saved copy's records and state, each thread's body, list rows, and lists as last loaded.
///
/// It lives in Application Support under `saved-mail/<account>`, with file protection that lets
/// the background sync read it after the first unlock. The records, rows and lists are held in
/// memory and written a moment after they change; bodies are a file each, read and written off the
/// main thread. Encrypted messages stay encrypted here; `DecryptedStore` keeps them opened.
@MainActor
final class MailStore {
  private struct CopyFile: Codable {
    var state = SavedState()
    var records: [String: SavedThread] = [:]
  }

  private let folder: URL?
  private var copy = CopyFile()
  private var rows: [String: ThreadSummary] = [:]
  private var lists: [String: SavedList] = [:]
  private var saving: Task<Void, Never>?
  /// threads whose rows stay besides saved and listed ones (snoozed threads and email todos,
  /// which the Snoozed and Todos views show offline); nil while not yet known, when no row goes.
  var keptRows: () -> Set<String>? = { nil }
  // writes under way off the main thread, which `clear()` waits out.
  private var writes: [UUID: Task<Void, Never>] = [:]
  private var cleared = false
  private nonisolated static let protection: Data.WritingOptions = [
    .atomic, .completeFileProtectionUntilFirstUserAuthentication,
  ]

  /// a store for `account` (the Firebase uid) on disk, or in memory alone when nil.
  init(account: String?) {
    folder = account.map { account in
      let name = account.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account"
      return Self.root.appending(path: name)
    }
  }

  /// where every account's saved mail lives.
  static let root = URL.applicationSupportDirectory.appending(path: "saved-mail")

  private var bodies: URL? { folder?.appending(path: "bodies") }

  private func bodyFile(_ id: String) -> URL? {
    let name = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
    return bodies?.appending(path: "\(name).json")
  }

  /// read what an earlier run saved, and delete bodies an earlier run left with no record (one
  /// cut short between writing a body and its record), as Android's `pruneUnsavedThreads`.
  func load() async {
    guard let folder, let bodies else { return }
    let started = Date()
    let read = await Task.detached {
      let decoder = JSONDecoder()
      let copy = (try? Data(contentsOf: folder.appending(path: "copy.json")))
        .flatMap { try? decoder.decode(CopyFile.self, from: $0) }
      let rows = (try? Data(contentsOf: folder.appending(path: "rows.json")))
        .flatMap { try? decoder.decode([String: ThreadSummary].self, from: $0) }
      let lists = (try? Data(contentsOf: folder.appending(path: "lists.json")))
        .flatMap { try? decoder.decode([String: SavedList].self, from: $0) }
      Self.pruneBodies(bodies, keeping: Set((copy?.records ?? [:]).keys), before: started)
      return (copy, rows, lists)
    }.value
    let (copy, rows, lists) = read
    self.copy = copy ?? CopyFile()
    self.rows = rows ?? [:]
    self.lists = lists ?? [:]
  }

  /// the saved copy's state.
  var state: SavedState {
    get { copy.state }
    set {
      copy.state = newValue
      saveSoon()
    }
  }

  /// every saved thread's record, by thread id.
  var records: [String: SavedThread] { copy.records }

  /// keep saved threads' records.
  func putRecords(_ entries: [String: SavedThread]) {
    guard !entries.isEmpty else { return }
    copy.records.merge(entries) { _, new in new }
    saveSoon()
  }

  /// a thread's row, as last read.
  func row(_ id: String) -> ThreadSummary? { rows[id] }

  /// every row held.
  var allRows: [ThreadSummary] { Array(rows.values) }

  /// keep rows.
  func putRows(_ summaries: [ThreadSummary]) {
    guard !summaries.isEmpty else { return }
    for summary in summaries { rows[summary.id] = summary }
    saveSoon()
  }

  /// a list as last loaded, by its key.
  func list(_ key: String) -> SavedList? { lists[key] }

  /// keep a list as just loaded.
  func putList(_ key: String, _ list: SavedList) {
    guard lists[key] != list else { return }
    lists[key] = list
    saveSoon()
  }

  // deletes the body files in `bodies` written before `before` whose thread isn't in `keeping`.
  private nonisolated static func pruneBodies(
    _ bodies: URL, keeping: Set<String>, before: Date
  ) {
    let files = FileManager.default
    let found =
      (try? files.contentsOfDirectory(
        at: bodies, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for file in found where file.pathExtension == "json" {
      let id = file.deletingPathExtension().lastPathComponent.removingPercentEncoding
      let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
      guard let id, !keeping.contains(id), let modified, modified < before else { continue }
      try? files.removeItem(at: file)
    }
  }

  /// a saved thread's body.
  func body(_ id: String) async -> SavedBody? {
    if let file = bodyFile(id) {
      await Task.detached {
        (try? Data(contentsOf: file)).flatMap {
          try? JSONDecoder().decode(SavedBody.self, from: $0)
        }
      }.value
    } else {
      nil
    }
  }

  /// keep a thread's body; false when it couldn't be written.
  @discardableResult
  func putBody(_ body: SavedBody) async -> Bool {
    guard !cleared, let file = bodyFile(body.thread.id), let bodies else { return false }
    return await writing {
      guard let data = try? JSONEncoder().encode(body) else { return false }
      try? FileManager.default.createDirectory(at: bodies, withIntermediateDirectories: true)
      return (try? data.write(to: file, options: Self.protection)) != nil
    }
  }

  // runs `work` off the main thread as one of the writes `clear()` waits out.
  private func writing<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
    let id = UUID()
    let task = Task.detached(operation: work)
    writes[id] = Task { _ = await task.value }
    defer { writes[id] = nil }
    return await task.value
  }

  /// drop threads' records and bodies; their rows stay while a list names them.
  func drop(_ ids: [String]) async {
    guard !ids.isEmpty else { return }
    for id in ids { copy.records[id] = nil }
    saveSoon()
    let files = ids.compactMap(bodyFile)
    await Task.detached {
      for file in files { try? FileManager.default.removeItem(at: file) }
    }.value
  }

  /// drop threads Gmail no longer has: records, bodies, rows, and their places in lists.
  func forget(_ ids: [String]) async {
    guard !ids.isEmpty else { return }
    let gone = Set(ids)
    for id in ids { rows[id] = nil }
    lists = lists.mapValues { list in
      SavedList(ids: list.ids.filter { !gone.contains($0) }, nextPageToken: list.nextPageToken)
    }
    await drop(ids)
  }

  /// how many bytes the store takes on the device.
  func bytes() async -> Int64 {
    guard let folder else { return 0 }
    return await Task.detached {
      var total: Int64 = 0
      let files = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.fileSizeKey])
      while let file = files?.nextObject() as? URL {
        total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
      }
      return total
    }.value
  }

  /// the contacts an earlier run kept, for suggestions while Gmail can't be reached.
  func contacts() async -> [Contact] {
    if let folder {
      await Task.detached {
        (try? Data(contentsOf: folder.appending(path: "contacts.json")))
          .flatMap { try? JSONDecoder().decode([Contact].self, from: $0) } ?? []
      }.value
    } else {
      []
    }
  }

  /// keep `contacts` as last read, in place of what was kept.
  func putContacts(_ contacts: [Contact]) async {
    guard let folder, !cleared else { return }
    await writing {
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      if let data = try? JSONEncoder().encode(contacts) {
        try? data.write(to: folder.appending(path: "contacts.json"), options: Self.protection)
      }
    }
  }

  /// forget everything, on disk too, deleting off the main thread; nothing is written after,
  /// and a write under way is removed once it ends, before this returns.
  func clear() async {
    cleared = true
    saving?.cancel()
    copy = CopyFile()
    rows = [:]
    lists = [:]
    guard let folder else { return }
    let pending = Array(writes.values)
    await Task.detached { try? FileManager.default.removeItem(at: folder) }.value
    guard !pending.isEmpty else { return }
    for write in pending { await write.value }
    await Task.detached { try? FileManager.default.removeItem(at: folder) }.value
  }

  // writes the records, rows and lists a moment after the last change. Rows only a dropped
  // thread or a list no longer naming them held go, but those `keptRows` names.
  private func saveSoon() {
    guard let folder, !cleared else { return }
    saving?.cancel()
    saving = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(300))
      guard let self, !Task.isCancelled, !self.cleared else { return }
      if var named = self.keptRows() {
        named.formUnion(self.copy.records.keys)
        for list in self.lists.values { named.formUnion(list.ids) }
        self.rows = self.rows.filter { named.contains($0.key) }
      }
      let copy = self.copy
      let rows = self.rows
      let lists = self.lists
      await self.writing {
        let encoder = JSONEncoder()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? encoder.encode(copy) {
          try? data.write(to: folder.appending(path: "copy.json"), options: Self.protection)
        }
        if let data = try? encoder.encode(rows) {
          try? data.write(to: folder.appending(path: "rows.json"), options: Self.protection)
        }
        if let data = try? encoder.encode(lists) {
          try? data.write(to: folder.appending(path: "lists.json"), options: Self.protection)
        }
      }
    }
  }
}
