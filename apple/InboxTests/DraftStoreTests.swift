import Foundation
import Testing

@testable import Inbox

/// a key vault that can be locked, as the Keychain is before the first unlock after a restart.
private final class LockableVault: KeyVault, @unchecked Sendable {
  private let lock = NSLock()
  private var key: String?
  private var locked = false

  var stored: String? { lock.withLock { key } }

  func setLocked(_ value: Bool) {
    lock.withLock { locked = value }
  }

  func load() throws -> String? {
    try lock.withLock {
      if locked { throw KeychainError(status: errSecInteractionNotAllowed) }
      return key
    }
  }

  func store(_ armoredKey: String) throws {
    try lock.withLock {
      if locked { throw KeychainError(status: errSecInteractionNotAllowed) }
      key = armoredKey
    }
  }

  func delete() {
    lock.withLock { key = nil }
  }
}

/// drafts kept on the device across launches, sealed under a key in the Keychain.
@MainActor
struct DraftStoreTests {
  private let folder = URL.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)")

  private func files() -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
  }

  private func kept(_ vault: LockableVault, _ draft: Draft) async {
    let store = DraftStore(folder: folder, keyVault: vault)
    await store.ready()
    store.save(draft)
    await store.written()
  }

  @Test func draftsStayWhileTheKeychainIsLocked() async {
    let vault = LockableVault()
    var draft = Draft()
    draft.subject = "Kept"
    await kept(vault, draft)
    let key = vault.stored
    #expect(key != nil)
    vault.setLocked(true)
    let next = DraftStore(folder: folder, keyVault: vault)
    await next.ready()
    #expect(next.all.isEmpty)
    var typed = Draft()
    typed.subject = "Typed while locked"
    next.save(typed)
    await next.written()
    #expect(files().count == 1)
    vault.setLocked(false)
    await next.ready()
    #expect(Set(next.all.map(\.draft.subject)) == ["Kept", "Typed while locked"])
    #expect(vault.stored == key)
    await next.written()
    #expect(files().count == 2)
    try? FileManager.default.removeItem(at: folder)
  }

  @Test func draftsWhoseKeyIsGoneAreDropped() async {
    let vault = LockableVault()
    await kept(vault, Draft())
    vault.delete()
    let next = DraftStore(folder: folder, keyVault: vault)
    await next.ready()
    #expect(next.all.isEmpty)
    #expect(files().isEmpty)
    try? FileManager.default.removeItem(at: folder)
  }

  @Test func aSaveWithNoOutboxDocKeepsTheStoredOne() {
    let store = DraftStore(folder: nil, keyVault: nil)
    var draft = Draft()
    draft.outboxId = "o1"
    store.save(draft)
    draft.outboxId = nil
    store.save(draft)
    #expect(store.get(draft.localId)?.draft.outboxId == "o1")
  }
}
