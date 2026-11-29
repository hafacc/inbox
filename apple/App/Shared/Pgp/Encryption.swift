import Foundation
import InboxCore
import Observation

#if canImport(UIKit)
  import UIKit
#endif

/// where encrypted mail stands for the account on this device.
enum EncryptionStatus: Sendable {
  /// the account doc hasn't been read yet.
  case loading
  /// no active @hafa.cc address, so nothing to set up.
  case noAddress
  /// the address is active but encryption isn't set up.
  case off
  /// set up, but this device hasn't unlocked the key.
  case locked
  /// set up and unlocked here.
  case unlocked
}

/// encrypted mail is needed but this device hasn't unlocked the key.
struct MailLockedError: Error {}

/// a send stopped: a recipient's key couldn't be looked up in time (offline, a slow network).
struct UnknownKeysError: Error {
  /// what the send's failure says.
  static let text = "Couldn't check who can get encrypted mail. Try again once you're online."
}

/// encryption isn't set up, or the key isn't the account's.
struct EncryptionSetupError: Error {}

/// one message of a send as Gmail takes it: its RFC 822 text and, for an encrypted Bcc copy,
/// its one recipient.
struct OutgoingMessage: Sendable, Hashable {
  /// the message as Gmail's drafts take it.
  var mime: String
  /// the Bcc recipient of an encrypted copy; nil for the main message.
  var bccCopy: Person? = nil
  /// whether it is encrypted.
  var encrypted = false
  /// why it goes as is though a recipient has a key, as its `X-Inbox-Unencrypted` header says.
  var plainReason: PlainReason? = nil
}

/// what opens encrypted mail for a backend: a thread's messages decrypted where they are
/// encrypted, and an encrypted draft's message decrypted for the composer.
@MainActor
protocol MailDecrypting: AnyObject {
  /// a thread's messages as the screen shows them: encrypted ones decrypted, or locked with why.
  func messages(of thread: GmailThread) async throws -> [MailMessage]

  /// a draft's message ready for the composer, decrypted when it is encrypted; throws
  /// ``MailLockedError`` when this device can't.
  func openDraft(_ message: GmailMessage) async throws -> GmailMessage
}

/// encrypted mail for one account (docs/pgp-contract.md), as Android's `Encryption`.
///
/// it sets up and unlocks the key with a passkey or the recovery phrase, decrypts threads and
/// drafts, and builds outgoing mail. The unlocked private key lives in memory and in the device's
/// Keychain (``KeyVault``), never anywhere else.
@MainActor
@Observable
final class Encryption: MailDecrypting {
  /// recipients' keys.
  let directory: KeyDirectory
  /// the account as this device last read it, with a record it just wrote standing in until
  /// Firestore reports it.
  private(set) var account = AccountState()
  /// subject and text of decrypted threads, by thread id, for the thread list.
  private(set) var previews: [String: DecryptedPreview] = [:]
  /// whether this device holds the unlocked key.
  private(set) var unlocked: Bool
  /// whether encryption is shown at all, nil until that is known.
  ///
  /// for now only accounts with the `admin` claim (``MailBackend/adminUpdates()``) see it. Without it
  /// the app acts as if encryption didn't exist; drop this flag to show encryption to everyone.
  var available: Bool?

  @ObservationIgnored private weak var backend: (any MailBackend)?
  @ObservationIgnored private let uid: String
  @ObservationIgnored private let gmailAddress: String
  @ObservationIgnored private let vault: any KeyVault
  @ObservationIgnored private var privateKey: String?
  // the Keychain was locked when the key was read, so it is read again later.
  @ObservationIgnored private var keyUnread = false
  @ObservationIgnored private var checkedPublicKey: String?
  @ObservationIgnored private var awaitingPublicKey: String?
  @ObservationIgnored private var opened: [String: MailMessage] = [:]
  @ObservationIgnored private let store: DecryptedStore
  @ObservationIgnored private var wanted: [String] = []
  @ObservationIgnored private var revealing: Task<Void, Never>?
  /// called with a thread's preview once its messages are decrypted.
  @ObservationIgnored var onPreview: ((String, DecryptedPreview) -> Void)?
  /// called once this device unlocks the key, so open screens decrypt.
  @ObservationIgnored var onUnlocked: (() -> Void)?

  /// encryption for the account of `backend`.
  init(backend: any MailBackend) {
    self.backend = backend
    uid = backend.accountId
    gmailAddress = backend.email
    vault = backend.keyVault
    do {
      privateKey = try backend.keyVault.load()
    } catch {
      keyUnread = true
    }
    unlocked = privateKey != nil
    store = backend.decryptedStore
    previews = store.previews()
    directory = KeyDirectory(store: backend.keyCache) { [weak backend] address in
      await backend?.lookupKey(address) ?? .unreachable
    }
    Task { [weak self, store] in
      await store.load()
      self?.takeStoredPreviews()
    }
  }

  // shows the previews an earlier run kept, once they are read.
  private func takeStoredPreviews() {
    for (id, preview) in store.previews() where previews[id] == nil {
      previews[id] = preview
      onPreview?(id, preview)
    }
  }

  /// the account's key record, or nil when encryption isn't set up.
  var record: PgpRecord? { account.pgp }

  /// the account's @hafa.cc address, lower-cased, when it has one.
  var ownAddress: String? { account.hafaAddress.map(PlainAddress.addressKey) }

  /// whether drafts may be written to the device: the account is read, and it has no key or
  /// this device has unlocked it, as Android's `keepsComposerState`.
  var keepsComposerState: Bool { account.profileLoaded && (account.pgp == nil || unlocked) }

  /// where encrypted mail stands.
  var status: EncryptionStatus {
    if !account.profileLoaded {
      .loading
    } else if account.pgp != nil {
      unlocked ? .unlocked : .locked
    } else if account.hafaAddress != nil && account.addressActive {
      .off
    } else {
      .noAddress
    }
  }

  /// take the account as Firestore now has it; lock this device when the key changed or was
  /// removed elsewhere.
  func update(_ state: AccountState) {
    var state = state
    if let awaiting = awaitingPublicKey {
      if state.pgp?.publicKey == awaiting {
        awaitingPublicKey = nil
      } else {
        state.pgp = account.pgp
      }
    }
    account = state
    guard state.profileLoaded, let key = privateKey else { return }
    guard let record = state.pgp else { return lockDevice() }
    if checkedPublicKey != record.publicKey {
      if Self.sameKey(record.publicKey, key) {
        checkedPublicKey = record.publicKey
      } else {
        lockDevice()
      }
    }
  }

  private static func sameKey(_ publicKey: String, _ privateKey: String) -> Bool {
    guard let one = try? Pgp.fingerprintOf(publicKey),
      let other = try? Pgp.fingerprintOf(privateKey)
    else { return false }
    return one == other
  }

  private func storeOnDevice(_ key: String) throws {
    try vault.store(key)
    privateKey = key
    checkedPublicKey = nil
    unlocked = true
    opened = [:]
    onUnlocked?()
  }

  private func lockDevice() {
    privateKey = nil
    keyUnread = false
    checkedPublicKey = nil
    unlocked = false
    vault.delete()
    opened = [:]
    previews = [:]
    wanted = []
    revealing?.cancel()
    revealing = nil
    store.clear()
    // opened attachments can be decrypted ones.
    Task.detached { try? FileManager.default.removeItem(at: MailModel.attachmentsFolder) }
  }

  /// read the key again when the Keychain was locked as it was first read, now the device is
  /// unlocked.
  func reloadKey() {
    // what an earlier run decrypted was unreadable too; its previews show once read.
    Task { [weak self, store] in
      await store.load()
      self?.takeStoredPreviews()
    }
    guard keyUnread, privateKey == nil else { return }
    let key: String?
    do {
      key = try vault.load()
    } catch {
      return
    }
    keyUnread = false
    guard let key else { return }
    privateKey = key
    unlocked = true
    opened = [:]
    // checked against the account first: a key changed elsewhere meanwhile locks instead.
    update(account)
    if privateKey != nil { onUnlocked?() }
  }

  /// forget everything this device keeps for encrypted mail: the key, the key cache and what was
  /// decrypted, as signing out does.
  func forgetDevice() {
    lockDevice()
    store.close()
    directory.clear()
  }

  private func requireRecord() throws -> PgpRecord {
    guard let record = account.pgp else { throw EncryptionSetupError() }
    return record
  }

  private func write(_ record: PgpRecord?) async throws {
    guard let backend else { throw EncryptionSetupError() }
    awaitingPublicKey = record?.publicKey
    account.pgp = record
    do {
      try await backend.writePgp(record)
    } catch {
      awaitingPublicKey = nil
      throw error
    }
  }

  /// a new key pair for the account's @hafa.cc address, under `name`.
  func newKeyPair(name: String) async throws -> PgpKeyPair {
    guard let address = account.hafaAddress else { throw EncryptionSetupError() }
    return try await Task.detached { try Pgp.generateKeyPair(address: address, name: name) }.value
  }

  private static var deviceName: String {
    #if canImport(UIKit)
      UIDevice.current.model
    #else
      "Mac"
    #endif
  }

  /// make a passkey (the system prompt) and seal `privateKey` with it; `existing` are the
  /// passkeys already listed.
  func createPasskey(privateKey: String, existing: [SealedCopy]) async throws -> SealedCopy {
    guard let address = account.hafaAddress else { throw EncryptionSetupError() }
    let created = try await Passkeys.create(
      uid: uid, name: gmailAddress, displayName: address, existing: existing.map(\.credentialId))
    let sealed = try await Task.detached { try Pgp.seal(created.secret, privateKey) }.value
    return SealedCopy(
      credentialId: created.credentialId, salt: created.salt, sealedPrivateKey: sealed,
      name: String(Self.deviceName.prefix(PgpRecord.maxName)), addedAt: Date().epochMs)
  }

  /// store a new key pair (setup, or reset): its passkey copies and its recovery phrase copy,
  /// then unlock here.
  func finishSetup(pair: PgpKeyPair, sealed: [SealedCopy], phrase: String) async throws {
    let recovery = try await Task.detached {
      try Pgp.sealWithPhrase(phrase, privateKey: pair.privateKey)
    }.value
    lockDevice()
    try await write(PgpRecord(publicKey: pair.publicKey, sealed: sealed, recoverySealed: recovery))
    try storeOnDevice(pair.privateKey)
  }

  /// unlock with a passkey (the system prompt); throws ``PasskeyError`` or `SealError`.
  func unlockWithPasskey() async throws {
    let record = try requireRecord()
    let asserted = try await Passkeys.assert(
      Dictionary(
        record.sealed.map { ($0.credentialId, $0.salt) }, uniquingKeysWith: { one, _ in one }))
    guard
      let copy = record.sealed.first(where: {
        Passkeys.normalizedId($0.credentialId) == asserted.credentialId
      })
    else { throw PasskeyError(problem: .noneFound) }
    let key = try await Task.detached { try Pgp.unseal(asserted.secret, copy.sealedPrivateKey) }
      .value
    guard Self.sameKey(record.publicKey, key) else { throw EncryptionSetupError() }
    try storeOnDevice(key)
  }

  /// unlock with the recovery phrase; throws `SealError` for a wrong phrase.
  func unlockWithPhrase(_ phrase: String) async throws {
    let record = try requireRecord()
    let sealed = record.recoverySealed
    let key = try await Task.detached { try Pgp.unsealWithPhrase(phrase, sealed: sealed) }.value
    guard Self.sameKey(record.publicKey, key) else { throw EncryptionSetupError() }
    try storeOnDevice(key)
  }

  /// add a passkey for this device (unlocked only).
  func addPasskey() async throws {
    let record = try requireRecord()
    guard let key = privateKey else { throw MailLockedError() }
    let copy = try await createPasskey(privateKey: key, existing: record.sealed)
    var latest = try requireRecord()
    latest.sealed = Array((latest.sealed + [copy]).suffix(PgpRecord.maxPasskeys))
    try await write(latest)
  }

  /// stop a passkey from unlocking mail.
  func removePasskey(_ credentialId: String) async throws {
    var record = try requireRecord()
    record.sealed.removeAll { $0.credentialId == credentialId }
    try await write(record)
  }

  /// replace the recovery phrase's copy with one sealed under `phrase` (unlocked only).
  func replaceRecoveryPhrase(_ phrase: String) async throws {
    guard let key = privateKey else { throw MailLockedError() }
    let recovery = try await Task.detached { try Pgp.sealWithPhrase(phrase, privateKey: key) }
      .value
    var record = try requireRecord()
    record.recoverySealed = recovery
    try await write(record)
  }

  private func verificationKeys(_ sender: String?) async -> [String] {
    guard let sender else { return [] }
    if sender == ownAddress, let own = account.pgp?.publicKey {
      return [own]
    } else {
      return [await directory.lookup(sender)].compactMap { $0 }
    }
  }

  private func locked(_ message: GmailMessage, _ state: LockState) -> MailMessage {
    var shown = GmailReading.message(Pgp.lockedMessage(message))
    shown.snippet = ""
    shown.lock = MessageLock(state: state)
    return shown
  }

  // a kept decrypted message as the thread shows it, with its read and draft state as now.
  private func shown(_ kept: StoredDecrypted, plain: MailMessage) -> MailMessage {
    var shown = GmailReading.message(kept.message)
    shown.date = plain.date
    shown.unread = plain.unread
    shown.isDraft = plain.isDraft
    shown.snippet = kept.snippet
    shown.lock = kept.lock
    return shown
  }

  // opens one encrypted message: from memory, else from the device's store, else fetched raw
  // and decrypted, then kept in both.
  private func open(_ message: GmailMessage, inThread threadOfMessage: String) async throws
    -> MailMessage
  {
    let plain = GmailReading.message(message)
    if var known = opened[message.id] {
      known.unread = plain.unread
      return known
    }
    if let kept = store.get(message.id) {
      let restored = shown(kept, plain: plain)
      opened[message.id] = restored
      return restored
    }
    guard let key = privateKey, let backend else { return locked(message, .locked) }
    let raw = try await backend.rawMessage(id: message.id)
    let verification = await verificationKeys(Pgp.senderAddress(message))
    let id = message.id
    let threadId = message.threadId
    let labelIds = message.labelIds
    do {
      let mail = try await Task.detached {
        try Pgp.decryptedRawMail(
          id: id, threadId: threadId, labelIds: labelIds, bytes: raw, decryptionKeys: [key],
          verificationKeys: verification)
      }.value
      let kept = StoredDecrypted(
        threadId: threadOfMessage, message: mail.message, snippet: mail.snippet, lock: mail.lock,
        date: plain.date.epochMs)
      store.put(message.id, kept)
      let opening = shown(kept, plain: plain)
      opened[message.id] = opening
      return opening
    } catch let error as PgpError {
      switch error.code {
      case .notEncrypted: return plain
      case .wrongKey: return locked(message, .wrongKey)
      case .malformed: return locked(message, .malformed)
      }
    } catch {
      return locked(message, .malformed)
    }
  }

  func messages(of thread: GmailThread) async throws -> [MailMessage] {
    let messages = thread.messages ?? []
    var shown: [MailMessage] = []
    for message in messages {
      shown.append(
        Pgp.isEncryptedMessage(message)
          ? try await open(message, inThread: thread.id) : GmailReading.message(message))
    }
    let decrypted = shown.filter { $0.lock?.state == .open }
    if !decrypted.isEmpty {
      let preview = DecryptedStore.threadPreview(
        decrypted.map { message in
          DecryptedPreview(
            subject: message.subject, snippet: message.snippet, date: message.date.epochMs)
        })
      if previews[thread.id] != preview {
        previews[thread.id] = preview
        onPreview?(thread.id, preview)
      }
    }
    noteAutocrypt(messages)
    return shown
  }

  private func noteAutocrypt(_ messages: [GmailMessage]) {
    for message in messages {
      let labels = message.labelIds ?? []
      guard !labels.contains(SystemLabel.spam), !labels.contains(SystemLabel.draft),
        let sender = Pgp.senderAddress(message), sender != ownAddress,
        let header = Pgp.autocryptFor(Pgp.autocryptValues(message), fromAddress: sender),
        let key = Pgp.keyFromAnswer(header.keydata, address: sender)
      else { continue }
      directory.noteAutocrypt(sender, key: key, messageDate: message.receivedAt ?? 0)
    }
  }

  /// decrypt the encrypted messages of `threadIds` whose previews this device lacks, in the
  /// background, one thread at a time, so the list shows their subjects and text without their
  /// being opened, as Android's saved copy decrypts the encrypted mail it keeps.
  func wantPreviews(_ threadIds: [String]) {
    guard privateKey != nil else { return }
    for id in threadIds where previews[id] == nil && !wanted.contains(id) {
      wanted.append(id)
    }
    guard revealing == nil, !wanted.isEmpty else { return }
    revealing = Task { [weak self, store] in
      await store.load()
      while let self, !Task.isCancelled, !self.wanted.isEmpty {
        let id = self.wanted.removeFirst()
        guard self.previews[id] == nil, let backend = self.backend else { continue }
        if let headers = try? await backend.messageHeaders(threadId: id, priority: .background) {
          _ = try? await self.messages(of: GmailThread(id: id, messages: headers))
        }
      }
      self?.revealing = nil
    }
  }

  /// the threads whose kept decrypted messages match a search, for searching offline.
  func searchCached(_ query: ParsedQuery) -> Set<String> {
    Set(store.all.filter { Pgp.matchesDecrypted(query, $0.message) }.map(\.threadId))
  }

  /// search inside encrypted mail, as Android's `searchEncrypted`.
  ///
  /// it runs `gmailQuery` (the search's operators and the encrypted-mail terms,
  /// `Pgp.encryptedSearchQuery`) a page at a time, newest first, decrypts each message the store
  /// doesn't hold and matches the free-text words of `query`; `onMatches` gets each page's matching
  /// thread ids. Nothing fetched here is kept. Stops after 200 messages.
  func searchEncrypted(
    _ query: ParsedQuery, gmailQuery: String, onMatches: ([String]) async -> Void
  ) async throws {
    guard let key = privateKey, let backend else { return }
    var pageToken: String?
    var examined = 0
    while examined < 200, !Task.isCancelled {
      let page = try await backend.messagePage(
        query: gmailQuery, pageToken: pageToken, priority: .visible)
      let stubs = (page.messages ?? []).prefix(200 - examined)
      examined += stubs.count
      var matches: [String] = []
      for stub in stubs {
        guard let threadId = stub.threadId, !matches.contains(threadId) else { continue }
        var message = store.get(stub.id)?.message
        if message == nil, let raw = try? await backend.rawMessage(id: stub.id) {
          let id = stub.id
          message = try? await Task.detached {
            try Pgp.decryptedRawMail(
              id: id, threadId: threadId, labelIds: nil, bytes: raw, decryptionKeys: [key],
              verificationKeys: []
            ).message
          }.value
        }
        if let message, Pgp.matchesDecrypted(query, message) { matches.append(threadId) }
      }
      if !matches.isEmpty { await onMatches(matches) }
      guard let next = page.nextPageToken else { break }
      pageToken = next
    }
  }

  func openDraft(_ message: GmailMessage) async throws -> GmailMessage {
    guard Pgp.isEncryptedMessage(message) else { return message }
    guard let key = privateKey, let backend else { throw MailLockedError() }
    let raw = try await backend.rawMessage(id: message.id)
    // signed by the account's own key, so its inner To and Cc are trusted.
    let own = [account.pgp?.publicKey].compactMap { $0 }
    let decrypted = try await Task.detached {
      try Pgp.decryptMessage(raw, decryptionKeys: [key], verificationKeys: own)
    }.value
    var opened = Pgp.decryptedMessage(message, decrypted)
    // a draft's Bcc list is the outer one: a canceled split send's has it all there, over its
    // first copy's inside.
    let outerBcc = (message.payload?.headers ?? []).filter { $0.name.lowercased() == "bcc" }
    if !outerBcc.isEmpty, var payload = opened.payload {
      payload.headers = (payload.headers ?? []).filter { $0.name.lowercased() != "bcc" } + outerBcc
      opened.payload = payload
    }
    return opened
  }

  /// what Send does about encryption for a message from `from` to `recipients`, by the keys
  /// known so far; always plain while encryption isn't ``available``.
  func sendEncryption(from: String, recipients: [String]) -> SendEncryption {
    guard available == true else { return .plain }
    return SendEncryption.of(
      from: from, recipients: recipients, known: directory.known,
      accountHasKey: account.pgp != nil, unlocked: unlocked)
  }

  /// whether sending this message has to ask for an unlock first.
  ///
  /// true when it would be encrypted but this device hasn't unlocked the key, by the lookups a
  /// send makes (``sendKeys(for:)``); a recipient that can't be told doesn't ask, and the send then
  /// fails with ``UnknownKeysError``.
  func needsUnlock(from: String, recipients: [String]) async -> Bool {
    guard available == true, account.pgp != nil, privateKey == nil else { return false }
    let checks = await sendKeys(for: recipients)
    guard !checks.values.contains(.unknown) else { return false }
    return Pgp.encryptionDecision(from: from, recipients: recipients, keys: Self.keys(checks))
      .encrypt
  }

  /// recipients' keys as a send tells them, by lower-cased address: each lookup given at most
  /// ``KeyDirectory/sendLookupWait``, all at once.
  func sendKeys(for recipients: [String]) async -> [String: KeyCheck] {
    let directory = directory
    return await withTaskGroup(of: (String, KeyCheck).self) { group in
      for address in Set(recipients.map(PlainAddress.addressKey)) {
        group.addTask { (address, await directory.keyWithin(address)) }
      }
      var checks: [String: KeyCheck] = [:]
      for await (address, check) in group { checks[address] = check }
      return checks
    }
  }

  // keys as the decision takes them: unknown counts as none.
  private static func keys(_ checks: [String: KeyCheck]) -> [String: String?] {
    checks.mapValues { check in
      if case .found(let key) = check { key } else { nil }
    }
  }

  /// the messages a draft goes out as (docs/pgp-contract.md "Sending").
  ///
  /// mail from the account's @hafa.cc address carries its Autocrypt header, and is encrypted when
  /// every recipient has a key; mail from @hafa.cc that goes as is though a recipient has a key
  /// carries `X-Inbox-Unencrypted` with why. A draft save is one message encrypted to everyone; a
  /// send is split by `Pgp.planEncryptedSends`. On a locked device either throws
  /// ``MailLockedError`` unless the user chose `unencrypted`, so it waits for an unlock rather than
  /// going in the clear. A draft save decides from the keys the device has cached (any age), so
  /// it never waits on the network; a send looks them up (``sendKeys(for:)``) and throws
  /// ``UnknownKeysError`` when one can't be told, the account has a key and the user didn't
  /// choose `unencrypted`.
  func outgoing(_ draft: Draft, defaultFrom: Person, sending: Bool, unencrypted: Bool)
    async throws -> [OutgoingMessage]
  {
    var input = ComposeStart.input(draft, defaultFrom: defaultFrom)
    let from = input.from.email
    guard available == true, (try? Pgp.splitAddress(from).domain) == Pgp.encryptingDomain else {
      return [OutgoingMessage(mime: try Compose.buildMime(input))]
    }
    let record = account.pgp
    if let record, PlainAddress.addressKey(from) == ownAddress,
      let header = try? Pgp.autocryptHeaderValue(address: from, publicKey: record.publicKey)
    {
      input.extraHeaders.append(HeaderLine(name: "Autocrypt", value: header))
    }
    let recipients = (draft.to + draft.cc + draft.bcc).map(\.email)
    let keys: [String: String?]
    if sending {
      let checks = await sendKeys(for: recipients)
      if checks.values.contains(.unknown), record != nil, !unencrypted {
        throw UnknownKeysError()
      }
      keys = Self.keys(checks)
    } else {
      keys = Dictionary(
        recipients.map { address in
          (PlainAddress.addressKey(address), directory.cached(address))
        }, uniquingKeysWith: { first, _ in first })
    }
    let decision = Pgp.encryptionDecision(
      from: from, recipients: recipients, keys: keys, hasOwnKey: record != nil)
    let reason: PlainReason? =
      switch decision.reason {
      case .missingKeys: decision.warn ? .missingKeys : nil
      case .noOwnKey: .noOwnKey
      case .encrypt: unencrypted ? .chosen : nil
      default: nil
      }
    guard let record, decision.encrypt, !unencrypted else {
      if let reason {
        input.extraHeaders.append(HeaderLine(name: Pgp.plainReasonHeader, value: reason.rawValue))
      }
      return [OutgoingMessage(mime: try Compose.buildMime(input), plainReason: reason)]
    }
    // held until unlocked, as Android's `waitForUnlock`: never saved or sent in the clear.
    guard let signingKey = privateKey else { throw MailLockedError() }
    let ownKey = record.publicKey
    let built = input
    return try await Task.detached {
      if !sending {
        let everyone = Array(Set(recipients.map(PlainAddress.addressKey))).compactMap {
          keys[$0] ?? nil
        }
        let mime = try Pgp.encryptMime(
          try Compose.buildMime(built), encryptionKeys: everyone + [ownKey],
          signingKey: signingKey, boundary: MimeEncoding.randomBoundary())
        return [OutgoingMessage(mime: mime, encrypted: true)]
      } else {
        return try Pgp.planEncryptedSends(
          from: from, to: built.to, cc: built.cc, bcc: built.bcc
        ).map { send in
          var part = built
          part.to = send.to
          part.cc = send.cc
          part.bcc = send.bcc
          part.boundary = MimeEncoding.randomBoundary()
          let mime = try Pgp.encryptMime(
            try Compose.buildMime(part),
            encryptionKeys: send.encryptTo.compactMap { keys[$0] ?? nil } + [ownKey],
            signingKey: signingKey, boundary: MimeEncoding.randomBoundary(),
            bccCopy: send.kind == .bcc)
          return OutgoingMessage(
            mime: mime, bccCopy: send.kind == .bcc ? send.bcc.first.map(Person.init) : nil,
            encrypted: true)
        }
      }
    }.value
  }
}
