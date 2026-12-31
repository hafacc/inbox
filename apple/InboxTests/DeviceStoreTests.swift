import Foundation
import InboxCore
import Testing

@testable import Inbox

/// what the device keeps across launches: decrypted messages and the saved copy of mail, each
/// read again by a store made for the same account.
@MainActor
@Suite(.serialized) struct DeviceStoreTests {
  // a made-up account of its own for each test, so runs don't see each other's files.
  private let account = "test-\(UUID().uuidString)"

  private func entry(thread: String, message: String) -> StoredDecrypted {
    StoredDecrypted(
      threadId: thread, message: GmailMessage(id: message, threadId: thread), snippet: "Hi",
      lock: MessageLock(state: .open), date: 1)
  }

  private func row(_ id: String) -> ThreadSummary {
    ThreadSummary(
      id: id, subject: "Subject", snippet: "", senders: [], lastDate: Date(), sentDate: Date(),
      messageCount: 1, labelIds: [], hasDraft: false)
  }

  private func body(_ id: String) -> SavedBody {
    SavedBody(thread: GmailThread(id: id, messages: []), search: GmailReading.savedText([]))
  }

  // past the stores' write delays.
  private func written() async {
    try? await Task.sleep(for: .milliseconds(800))
  }

  @Test func decryptedMessagesOfThreadsNotSavedGoAtTheNextLaunch() async {
    let first = DecryptedStore(account: account)
    await first.load()
    first.put("m1", entry(thread: "saved", message: "m1"))
    first.put("m2", entry(thread: "gone", message: "m2"))
    await written()
    let next = DecryptedStore(account: account)
    #expect(next.all.isEmpty)
    await next.load()
    next.put("m3", entry(thread: "opened", message: "m3"))
    next.prune(keeping: ["saved"])
    #expect(Set(next.all.map(\.message.id)) == ["m1", "m3"])
    next.close()
    #expect(
      !FileManager.default.fileExists(atPath: DecryptedStore.root.appending(path: account).path))
  }

  @Test func aClosedDecryptedStoreKeepsNothing() async throws {
    let store = DecryptedStore(account: account)
    await store.load()
    store.put("m1", entry(thread: "t1", message: "m1"))
    store.close()
    store.put("m2", entry(thread: "t2", message: "m2"))
    #expect(store.all.isEmpty)
    await written()
    let next = DecryptedStore(account: account)
    await next.load()
    #expect(next.all.isEmpty)
    #expect(try KeychainVault(account: account, service: DecryptedStore.keyService).load() == nil)
  }

  @Test func aClearedDecryptedStoreKeepsWhatComesAfter() async {
    let store = DecryptedStore(account: account)
    await store.load()
    store.put("m1", entry(thread: "t1", message: "m1"))
    store.clear()
    store.put("m2", entry(thread: "t2", message: "m2"))
    await written()
    let next = DecryptedStore(account: account)
    await next.load()
    #expect(next.all.map(\.message.id) == ["m2"])
    next.close()
  }

  @Test func bodiesWithNoRecordGoAtTheNextLoad() async {
    let first = MailStore(account: account)
    await first.load()
    #expect(await first.putBody(body("kept")))
    #expect(await first.putBody(body("orphan")))
    first.putRecords(["kept": SavedThread(GmailThread(id: "kept", messages: []), openedAt: nil)])
    await written()
    let next = MailStore(account: account)
    await next.load()
    #expect(await next.body("kept") != nil)
    #expect(await next.body("orphan") == nil)
    await next.clear()
  }

  @Test func rowsOfSnoozedThreadsAndEmailTodosStay() async {
    let first = MailStore(account: account)
    await first.load()
    first.keptRows = { ["snoozed"] }
    first.putRows([row("snoozed"), row("other")])
    await written()
    let next = MailStore(account: account)
    await next.load()
    #expect(next.row("snoozed") != nil)
    #expect(next.row("other") == nil)
    await next.clear()
  }

  @Test func rowsStayWhileTheAccountIsntRead() async {
    let first = MailStore(account: account)
    await first.load()
    first.putRows([row("any")])
    await written()
    let next = MailStore(account: account)
    await next.load()
    #expect(next.row("any") != nil)
    await next.clear()
  }
}
