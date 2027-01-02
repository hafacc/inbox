import CryptoKit
import Foundation
import InboxCore

/// a decrypted message as the device keeps it.
struct StoredDecrypted: Codable, Sendable, Hashable {
  /// id of its thread.
  var threadId: String
  /// the message with its decrypted content and protected headers in place.
  var message: GmailMessage
  /// the start of its text.
  var snippet: String
  /// its lock and signature badge.
  var lock: MessageLock
  /// when Gmail received it, epoch milliseconds.
  var date: Int64

  /// what the thread list shows of it.
  var preview: DecryptedPreview {
    DecryptedPreview(
      subject: message.payload?.header("Subject") ?? "", snippet: snippet, date: date)
  }
}

/// decrypted messages kept on the device, encrypted at rest, as Android's `DecryptedStore`
/// (docs/pgp-contract.md "Offline cache and search"): the thread list's previews, opening a
/// thread again without decrypting it again, and searching inside encrypted mail offline.
///
/// Every message is kept in one file, sealed with AES-256-GCM under a key in the Keychain
/// (readable after the first unlock, on this device only), in Application Support with file
/// protection on top, and read off the main thread by ``load()``. A thread's messages go when it
/// leaves the saved copy of mail (`OfflineCopy`), and ``prune(keeping:)`` drops at each launch
/// those of threads not saved, as Android's `pruneUnsavedDecrypted`; the rest stay until the
/// account's key changes on another device (``clear()``) or sign-out (``close()``); either deletes
/// the key with the file, so nothing left on disk can be read again. The demo keeps them in memory
/// only.
@MainActor
final class DecryptedStore {
  private let file: URL?
  private let keyVault: (any KeyVault)?
  private var entries: [String: StoredDecrypted] = [:]
  // messages kept this run, which a prune leaves.
  private var keptThisRun: Set<String> = []
  private var loading: Task<Void, Never>?
  private var saving: Task<Void, Never>?
  // the write under way, which removes what it wrote when a clear came meanwhile.
  private var writing: Task<Void, Never>?
  // counts clears, so a write under way can tell one came.
  private var generation = 0
  private var closed = false
  // what an earlier run kept couldn't be read yet, as the Keychain was locked.
  private var unread = false
  // the threads a prune kept, and those removed, while what was kept couldn't be read.
  private var prunedTo: Set<String>?
  private var removedThreads: Set<String> = []

  /// where every account's store lives.
  static let root = URL.applicationSupportDirectory.appending(path: "decrypted")
  /// the Keychain service the stores' keys are kept under.
  static let keyService = "cc.hafa.inbox.decrypted"

  /// a store for `account` (the Firebase uid) on disk, or in memory alone when nil.
  init(account: String?) {
    if let account {
      let name = account.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account"
      file = Self.root.appending(path: name)
      keyVault = KeychainVault(account: account, service: Self.keyService)
    } else {
      file = nil
      keyVault = nil
    }
  }

  // the store's key, made when there is none and `making`; throws while the Keychain can't be
  // read.
  private nonisolated static func key(_ keyVault: any KeyVault, making: Bool) throws
    -> SymmetricKey?
  {
    if let stored = try keyVault.load(), let data = Data(base64Encoded: stored) {
      return SymmetricKey(data: data)
    }
    guard making else { return nil }
    let made = SymmetricKey(size: .bits256)
    let data = made.withUnsafeBytes { Data($0) }
    if (try? keyVault.store(data.base64EncodedString())) != nil {
      return made
    } else {
      return nil
    }
  }

  // what is kept, or nil while the key can't be read.
  private nonisolated static func read(_ file: URL, _ keyVault: any KeyVault)
    -> [String: StoredDecrypted]?
  {
    let key: SymmetricKey?
    do {
      key = try Self.key(keyVault, making: false)
    } catch {
      return nil
    }
    guard let key, let sealed = try? Data(contentsOf: file),
      let box = try? AES.GCM.SealedBox(combined: sealed),
      let json = try? AES.GCM.open(box, using: key),
      let stored = try? JSONDecoder().decode([String: StoredDecrypted].self, from: json)
    else { return [:] }
    return stored
  }

  /// read what an earlier run kept, off the main thread.
  ///
  /// messages kept meanwhile win. While the Keychain is locked nothing is read, and the next call
  /// tries again.
  func load() async {
    if loading == nil || unread {
      guard let file, let keyVault, !closed else { return }
      unread = false
      loading = Task {
        let stored = await Task.detached { Self.read(file, keyVault) }.value
        guard !Task.isCancelled else { return }
        guard let stored else {
          unread = true
          return
        }
        // prunes and removals made while it was unread hold for what is read now.
        let pruned = stored.filter { _, entry in
          !removedThreads.contains(entry.threadId)
            && (prunedTo.map { $0.contains(entry.threadId) } ?? true)
        }
        prunedTo = nil
        removedThreads = []
        entries = pruned.merging(entries) { _, kept in kept }
        if pruned.count != stored.count { saveSoon() }
      }
    }
    await loading?.value
  }

  /// drop the messages of threads not in `saved`, but those kept this run, as Android's
  /// `pruneUnsavedDecrypted` at a launch.
  func prune(keeping saved: Set<String>) {
    guard !closed else { return }
    if unread { prunedTo = saved }
    let kept = entries.filter { id, entry in
      saved.contains(entry.threadId) || keptThisRun.contains(id)
    }
    guard kept.count != entries.count else { return }
    entries = kept
    saveSoon()
  }

  // writes the whole store a moment after the last change, so a thread's messages write once.
  private func saveSoon() {
    guard let file, let keyVault, !closed else { return }
    saving?.cancel()
    saving = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      guard let self, !Task.isCancelled else { return }
      await self.writing?.value
      // what an earlier run kept joins first, so the write doesn't drop it.
      await self.load()
      guard !Task.isCancelled, !self.closed, !self.unread else { return }
      let snapshot = self.entries
      let generation = self.generation
      let write = Task { [weak self] in
        await Task.detached {
          guard let key = try? Self.key(keyVault, making: true),
            let json = try? JSONEncoder().encode(snapshot),
            let sealed = try? AES.GCM.seal(json, using: key).combined
          else { return }
          try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
          try? sealed.write(
            to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }.value
        guard self?.generation != generation else { return }
        // cleared while writing: what this wrote, and the key it may have made, go.
        try? FileManager.default.removeItem(at: file)
        keyVault.delete()
      }
      self.writing = write
      await write.value
      if self.writing == write { self.writing = nil }
    }
  }

  /// the decrypted message kept for `messageId`, if any.
  func get(_ messageId: String) -> StoredDecrypted? {
    entries[messageId]
  }

  /// keep a decrypted message.
  func put(_ messageId: String, _ entry: StoredDecrypted) {
    guard !closed else { return }
    keptThisRun.insert(messageId)
    guard entries[messageId] != entry else { return }
    entries[messageId] = entry
    saveSoon()
  }

  /// every decrypted message kept, for searching offline.
  var all: [StoredDecrypted] { Array(entries.values) }

  /// each thread's preview from the messages kept.
  func previews() -> [String: DecryptedPreview] {
    Dictionary(grouping: entries.values, by: \.threadId).mapValues { messages in
      Self.threadPreview(messages.map(\.preview))
    }
  }

  /// forget the decrypted messages of threads that left the saved copy of mail.
  func remove(threadIds: [String]) {
    guard !closed else { return }
    let gone = Set(threadIds)
    if unread { removedThreads.formUnion(gone) }
    let kept = entries.filter { !gone.contains($0.value.threadId) }
    guard kept.count != entries.count else { return }
    entries = kept
    saveSoon()
  }

  /// forget every decrypted message and the key they were sealed with, as a key changed on
  /// another device does; a write under way removes what it wrote once it ends.
  func clear() {
    generation += 1
    saving?.cancel()
    loading?.cancel()
    entries = [:]
    keptThisRun = []
    prunedTo = nil
    removedThreads = []
    unread = false
    if let file { try? FileManager.default.removeItem(at: file) }
    keyVault?.delete()
  }

  /// forget everything as ``clear()`` does, as sign-out does; nothing is kept after.
  func close() {
    closed = true
    clear()
  }

  /// a thread's preview from its messages' previews, as Android's: its first message's subject
  /// and its newest one's text.
  static func threadPreview(_ previews: [DecryptedPreview]) -> DecryptedPreview {
    let first = previews.min { $0.date < $1.date }
    let newest = previews.max { $0.date < $1.date }
    return DecryptedPreview(
      subject: first?.subject ?? "", snippet: newest?.snippet ?? "", date: newest?.date ?? 0)
  }
}
