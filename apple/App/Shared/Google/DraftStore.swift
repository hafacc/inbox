import CryptoKit
import Foundation
import InboxCore

/// a send waiting on a draft kept on the device: written to the Outbox once Gmail holds the draft.
struct PendingSend: Codable, Hashable, Sendable {
  /// the outbox doc it writes (or rewrites).
  var outboxId: String
  /// when it goes, epoch milliseconds.
  var sendAt: Int64
  /// the unshifted suggestion picked, epoch milliseconds; nil for a typed time or Send.
  var chosenAt: Int64?
  /// whether the user chose to send it without encryption.
  var unencrypted = false
  /// whether it is a send now with undo, rather than a scheduled one.
  var now = false
}

/// a draft as the device keeps it, as Android's `StoredDraft`.
struct StoredDraft: Codable, Hashable, Sendable {
  /// the draft.
  var draft: Draft
  /// changed since Gmail last got it.
  var dirty: Bool
  /// discarded; Gmail's copy is still to be deleted.
  var deleted: Bool
  /// a send waiting for the draft to reach Gmail.
  var pendingSend: PendingSend?
  /// when it last changed, epoch milliseconds.
  var updatedAt: Int64

  /// the draft's id on this device.
  var localId: String { draft.localId }
}

/// drafts being written, as Android's `DraftStore`.
///
/// what's here and not yet in Gmail is sent by the flush (`Sending`). Every draft is held in
/// memory, so each change is one step on the main actor, and written behind it to its own file
/// under Application Support's `drafts/<account>`, sealed with AES-256-GCM under a key in the
/// Keychain, since a draft can quote decrypted mail.
///
/// While ``persists`` says no (the account has a key this device hasn't unlocked), a draft stays
/// in memory only, except a send waiting for its draft to reach Gmail, which is written so it
/// isn't lost (docs/pgp-contract.md "Offline cache and search"). The demo keeps them in memory.
@MainActor
final class DraftStore {
  private let folder: URL?
  private let keyVault: (any KeyVault)?
  private var drafts: [String: StoredDraft] = [:]
  private var loading: Task<Void, Never>?
  private var writing: Task<Void, Never>?
  private var closed = false
  // drafts kept on disk couldn't be read yet, as the Keychain was locked.
  private var unread = false

  /// whether drafts may be written to the device.
  var persists: () -> Bool = { true }

  /// a store for `account` (the Firebase uid) on disk, or in memory alone when nil.
  convenience init(account: String?) {
    if let account {
      self.init(
        folder: Self.root.appending(path: Self.folderName(account)),
        keyVault: KeychainVault(account: account, service: Self.keyService))
    } else {
      self.init(folder: nil, keyVault: nil)
    }
  }

  /// a store whose drafts are kept in `folder` under a key in `keyVault`, or in memory alone
  /// when either is nil.
  init(folder: URL?, keyVault: (any KeyVault)?) {
    self.folder = folder
    self.keyVault = keyVault
    read()
  }

  // reads the drafts kept from before; drafts changed meanwhile win over their stored copies.
  // While the key can't be read (before the first unlock) the files stay unread for later.
  private func read() {
    guard let folder, let keyVault else { return }
    let previous = loading
    loading = Task { [weak self] in
      await previous?.value
      let read = await Task.detached { Self.readAll(folder, keyVault) }.value
      guard let self, !self.closed else { return }
      guard let read else {
        self.unread = true
        return
      }
      let late = self.unread
      self.unread = false
      self.drafts = read.merging(self.drafts) { _, early in early }
      // drafts changed while the key couldn't be read weren't written.
      guard late else { return }
      for draft in self.drafts.values where self.persists() || draft.pendingSend != nil {
        self.write(draft)
      }
    }
  }

  private static let keyService = "cc.hafa.inbox.drafts"
  private static let root = URL.applicationSupportDirectory.appending(path: "drafts")

  private static func folderName(_ account: String) -> String {
    account.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account"
  }

  /// drop the drafts kept, and the keys they are sealed with, for every account but `account`
  /// (every account when nil), as Android drops another account's unsent work at sign-in.
  static func dropOthers(keeping account: String?) {
    let kept = account.map(folderName)
    let folders =
      (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
      ?? []
    for other in folders where other.lastPathComponent != kept {
      try? FileManager.default.removeItem(at: other)
    }
    KeychainVault.deleteAll(service: keyService, except: account)
  }

  /// wait until the drafts kept from before are read, trying again when the key couldn't be read
  /// before.
  func ready() async {
    await loading?.value
    guard unread, !closed else { return }
    read()
    await loading?.value
  }

  /// every draft on the device, oldest change first.
  var all: [StoredDraft] {
    drafts.values.sorted { left, right in
      left.updatedAt != right.updatedAt
        ? left.updatedAt < right.updatedAt : left.localId < right.localId
    }
  }

  /// one draft, or nil.
  func get(_ localId: String) -> StoredDraft? { drafts[localId] }

  /// change a draft (or create it from nil) in one step and return it as changed.
  ///
  /// nil from `change` leaves it as it was.
  @discardableResult
  func update(_ localId: String, _ change: (StoredDraft?) -> StoredDraft?) -> StoredDraft? {
    guard let next = change(drafts[localId]) else { return nil }
    drafts[localId] = next
    write(next)
    return next
  }

  /// change a draft in one step as ``update(_:_:)`` does, forgetting it when `change` returns
  /// nil.
  @discardableResult
  func replace(_ localId: String, _ change: (StoredDraft?) -> StoredDraft?) -> StoredDraft? {
    let next = change(drafts[localId])
    if let next {
      drafts[localId] = next
      write(next)
    } else {
      remove(localId)
    }
    return next
  }

  /// save typed changes; Gmail gets them at the next flush.
  ///
  /// a draft naming no outbox doc keeps the one its stored copy names.
  @discardableResult
  func save(_ draft: Draft) -> StoredDraft {
    let saved = update(draft.localId) { current in
      var kept = draft
      kept.draftId = current?.draft.draftId ?? draft.draftId
      kept.messageId = current?.draft.messageId ?? draft.messageId
      kept.draftThreadId = current?.draft.draftThreadId ?? draft.draftThreadId
      kept.outboxId = draft.outboxId ?? current?.draft.outboxId
      return StoredDraft(
        draft: kept, dirty: true, deleted: false, pendingSend: current?.pendingSend,
        updatedAt: Date().epochMs)
    }
    return saved ?? StoredDraft(draft: draft, dirty: true, deleted: false, updatedAt: 0)
  }

  /// forget a draft on this device.
  func remove(_ localId: String) {
    drafts[localId] = nil
    erase(localId)
  }

  /// write down what was kept in memory only, once drafts may be written again (after an
  /// unlock).
  func persistMemory() {
    guard persists() else { return }
    for draft in drafts.values { write(draft) }
  }

  /// how many drafts haven't reached Gmail as they stand: changed, discarded or waiting to send,
  /// for the sign-out question.
  var unsynced: Int {
    drafts.values.filter { $0.dirty || $0.deleted || $0.pendingSend != nil }.count
  }

  /// stop writing, as the session ends; what is kept stays as last written.
  func close() {
    closed = true
  }

  /// wait until every write and delete started so far is done.
  func written() async {
    await writing?.value
  }

  /// forget every draft and the key they were sealed with, as signing out does.
  func delete() {
    closed = true
    drafts = [:]
    let folder = folder
    let keyVault = keyVault
    let previous = writing
    writing = Task {
      await previous?.value
      await Task.detached {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        keyVault?.delete()
      }.value
    }
  }

  // a draft goes to disk when drafts may be written, or when it is a send that mustn't be lost;
  // otherwise any copy on disk goes.
  private func write(_ draft: StoredDraft) {
    guard let folder, let keyVault, !closed else { return }
    guard persists() || draft.pendingSend != nil else {
      erase(draft.localId)
      return
    }
    let previous = writing
    writing = Task {
      await previous?.value
      await Task.detached { Self.store(draft, folder, keyVault) }.value
    }
  }

  private func erase(_ localId: String) {
    guard let folder, !closed else { return }
    let previous = writing
    writing = Task {
      await previous?.value
      await Task.detached { try? FileManager.default.removeItem(at: Self.file(localId, folder)) }
        .value
    }
  }

  private nonisolated static func file(_ localId: String, _ folder: URL) -> URL {
    folder.appending(
      path: localId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? localId)
  }

  // the drafts' key, made when there is none and `making`; throws while the Keychain can't be read.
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

  private nonisolated static func store(
    _ draft: StoredDraft, _ folder: URL, _ keyVault: any KeyVault
  ) {
    guard let key = try? key(keyVault, making: true),
      let json = try? JSONEncoder().encode(draft),
      let sealed = try? AES.GCM.seal(json, using: key).combined
    else { return }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? sealed.write(
      to: file(draft.localId, folder),
      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  // every draft kept, or nil while the key can't be read; a file that can't be opened (its key
  // gone) is deleted unread.
  private nonisolated static func readAll(_ folder: URL, _ keyVault: any KeyVault)
    -> [String: StoredDraft]?
  {
    let key: SymmetricKey?
    do {
      key = try Self.key(keyVault, making: false)
    } catch {
      return nil
    }
    let files =
      (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
    var read: [String: StoredDraft] = [:]
    for file in files {
      guard let key, let sealed = try? Data(contentsOf: file),
        let box = try? AES.GCM.SealedBox(combined: sealed),
        let json = try? AES.GCM.open(box, using: key),
        let draft = try? JSONDecoder().decode(StoredDraft.self, from: json)
      else {
        try? FileManager.default.removeItem(at: file)
        continue
      }
      read[draft.localId] = draft
    }
    return read
  }
}
