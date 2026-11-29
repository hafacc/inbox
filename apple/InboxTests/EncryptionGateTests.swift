import Foundation
import InboxCore
import Testing

@testable import Inbox

/// encryption shows only while `Encryption.available` (for now, the account's admin claim): the
/// composer's lock, warning and unlock ask come and go with it, and nothing reaches Gmail until it
/// is known, on the demo's mail.
@MainActor
@Suite struct EncryptionGateTests {
  // a model on the demo's mail once its account and claim are read, with Maya's key known.
  private func loaded(_ pgpState: DemoPgpState) async throws -> MailModel {
    let model = MailModel(backend: DemoBackend(pgpState: pgpState))
    model.start()
    for _ in 0..<500
    where model.encryption.available == nil || model.encryption.status == .loading {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(model.encryption.available == true)
    _ = await model.encryption.directory.keyWithin(DemoMail.maya.email)
    return model
  }

  private func state(_ model: MailModel) -> SendEncryption {
    model.encryption.sendEncryption(
      from: DemoPgp.hafaAddress, recipients: [PlainAddress.addressKey(DemoMail.maya.email)])
  }

  @Test func marksShowWhileAvailable() async throws {
    let model = try await loaded(.unlocked)
    #expect(state(model) == .encrypted)
    #expect(state(model).mark(unencrypted: false) == .lock)
    model.encryption.available = false
    #expect(state(model) == .plain)
    #expect(state(model).mark(unencrypted: false) == nil)
  }

  @Test func noSetUpOrUnlockWithoutIt() async throws {
    let off = try await loaded(.off)
    #expect(state(off).mark(unencrypted: false) == .warning)
    off.encryption.available = false
    #expect(state(off) == .plain)

    let locked = try await loaded(.locked)
    #expect(state(locked) == .locked)
    locked.encryption.available = false
    #expect(state(locked) == .plain)
    #expect(
      !(await locked.encryption.needsUnlock(
        from: DemoPgp.hafaAddress, recipients: [DemoMail.maya.email])))
  }

  @Test func sendsWaitForTheClaimThenGoEncrypted() async throws {
    let backend = DemoBackend(admin: nil)
    let model = MailModel(backend: backend)
    model.start()
    for _ in 0..<500 where model.encryption.status == .loading {
      try await Task.sleep(for: .milliseconds(10))
    }
    try model.sending.sendNow(
      Draft(from: DemoPgp.me, to: [DemoMail.maya], subject: "Plans", body: "The gate code is 4512.")
    )
    try await Task.sleep(for: .seconds(1))
    #expect(model.encryption.available == nil)
    #expect(backend.savedMimes.isEmpty)
    backend.reportAdmin(true)
    for _ in 0..<500 where backend.savedMimes.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(!backend.savedMimes.isEmpty)
    #expect(
      backend.savedMimes.allSatisfy { $0.contains("multipart/encrypted") && !$0.contains("4512") })
  }
}
