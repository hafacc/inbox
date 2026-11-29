#if DEBUG
  import Foundation
  import InboxCore

  /// how the demo's encrypted mail starts: set up and unlocked, set up but locked on this
  /// device, or not set up.
  enum DemoPgpState {
    case unlocked
    case locked
    case off
  }

  /// the demo's encrypted mail: made-up key pairs for the account's @hafa.cc address and for
  /// Maya, made on each launch, an encrypted thread from Maya with a later reply of hers that
  /// Gmail filed in a thread of its own (the list joins it back), and keys for the people the
  /// composer locks.
  struct DemoPgp {
    /// the demo account's made-up @hafa.cc address.
    static let hafaAddress = "example@hafa.cc"
    /// the demo account at its @hafa.cc address.
    static let me = Person(name: "Alex Morgan", email: hafaAddress)
    /// the encrypted thread's id.
    static let threadId = "t-encrypted"
    /// the id of the thread Gmail filed the encrypted reply to it in.
    static let replyThreadId = "t-encrypted-reply"
    // a cheap Argon2id for the demo's recovery seal, so launching doesn't wait a second.
    private static let demoKdf = RecoveryKdf(
      name: "argon2id", memoryKiB: 19_456, iterations: 1, parallelism: 1)

    /// the account's key pair.
    let account: PgpKeyPair
    /// the record `users/{uid}.pgp` would hold.
    let record: PgpRecord
    /// public keys the demo's lookups find, by lower-cased address.
    let directory: [String: String]
    /// the encrypted thread.
    let thread: DemoBackend.StoredThread
    /// the encrypted reply to it in a thread of its own, as Gmail files one.
    let replyThread: DemoBackend.StoredThread
    /// raw RFC 822 text of its encrypted messages, by message id.
    let raw: [String: [UInt8]]

    /// the demo's key material and encrypted thread, dated from `now`; nil if a key can't be made.
    init?(now: Date) {
      guard let account = try? Pgp.generateKeyPair(address: Self.hafaAddress, name: "Alex Morgan"),
        let maya = try? Pgp.generateKeyPair(address: DemoMail.maya.email, name: "Maya Chen"),
        let jordan = try? Pgp.generateKeyPair(address: DemoMail.jordan.email, name: "Jordan Park"),
        let recovery = try? Pgp.sealWithPhrase(
          Pgp.generatePhrase(), privateKey: account.privateKey, kdf: Self.demoKdf),
        let passkeySeal = try? Pgp.seal(Pgp.randomBytes(32), account.privateKey)
      else { return nil }
      self.account = account
      record = PgpRecord(
        publicKey: account.publicKey,
        sealed: [
          SealedCopy(
            credentialId: Pgp.toBase64Url(Pgp.randomBytes(16)),
            salt: Pgp.toBase64Url(Pgp.randomBytes(32)), sealedPrivateKey: passkeySeal,
            name: "iPhone", addedAt: now.addingTimeInterval(-30 * 86_400).epochMs)
        ], recoverySealed: recovery)
      directory = [
        DemoMail.maya.email: maya.publicKey, DemoMail.jordan.email: jordan.publicKey,
      ]
      var raw: [String: [UInt8]] = [:]
      var messages: [GmailMessage] = []
      let notes: [(Person, Person, Int, String)] = [
        (
          DemoMail.maya, Self.me, 26,
          "Here's the lease draft before I sign. Can you look over clause 7 (the early exit "
            + "fee)? It seems high to me.\n\nThe code for the lockbox is 4812, keep that between "
            + "us.\n\nMaya"
        ),
        (
          Self.me, DemoMail.maya, 25,
          "Clause 7 is steep: two months' rent. Ask them to cap it at one. Everything else "
            + "reads fine.\n\nAlex"
        ),
        (
          DemoMail.maya, Self.me, 3,
          "They agreed to one month. Signing tomorrow at 10:00. Thanks for the second pair of "
            + "eyes!\n\nMaya"
        ),
      ]
      let split =
        "One more thing: they want the deposit by Friday. Could you check that's normal?\n\nMaya"
      var replyMessages: [GmailMessage] = []
      for (index, note) in (notes + [(DemoMail.maya, Self.me, 1, split)]).enumerated() {
        let (from, to, hoursAgo, text) = note
        let id = "m-encrypted-\(index)"
        let signer = from == DemoMail.maya ? maya : account
        let answers = (0..<index).map { "<m-encrypted-\($0)@demo.example>" }
        let input = ComposeInput(
          from: from.mailbox, to: [to.mailbox], cc: [], bcc: [],
          subject: index == 0 ? "Lease before I sign" : "Re: Lease before I sign",
          markdown: text, signature: nil, inReplyTo: answers.last, references: answers,
          quote: nil, attachments: [], calendar: nil, boundary: MimeEncoding.randomBoundary())
        guard let mime = try? Compose.buildMime(input),
          let encrypted = try? Pgp.encryptMime(
            mime, encryptionKeys: [account.publicKey, maya.publicKey],
            signingKey: signer.privateKey, boundary: MimeEncoding.randomBoundary())
        else { return nil }
        raw[id] = Array(encrypted.utf8)
        var labels: Set<String> = [SystemLabel.inbox]
        if from == Self.me { labels.insert(SystemLabel.sent) }
        if index >= notes.count - 1 { labels.insert(SystemLabel.unread) }
        let date = now.addingTimeInterval(-TimeInterval(hoursAgo * 3600))
        if index < notes.count {
          messages.append(
            Self.encryptedMessage(
              id: id, threadId: Self.threadId, mime: encrypted, labels: labels, date: date))
        } else {
          replyMessages.append(
            Self.encryptedMessage(
              id: id, threadId: Self.replyThreadId, mime: encrypted, labels: labels, date: date))
        }
      }
      self.raw = raw
      thread = DemoBackend.StoredThread(id: Self.threadId, messages: messages)
      replyThread = DemoBackend.StoredThread(id: Self.replyThreadId, messages: replyMessages)
    }

    /// a Gmail message for an encrypted MIME text, its payload the outer headers as Gmail shows
    /// them, with the `Message-ID` Gmail adds.
    static func encryptedMessage(
      id: String, threadId: String, mime: String, labels: Set<String>, date: Date
    ) -> GmailMessage {
      let outer = Pgp.parseMime(Array(mime.utf8))
      return GmailMessage(
        id: id, threadId: threadId, labelIds: labels.sorted(),
        snippet: "This is an OpenPGP/MIME encrypted message", historyId: "3",
        internalDate: String(date.epochMs),
        payload: GmailMessagePart(
          partId: "", mimeType: outer.type,
          headers: outer.headers.map { GmailHeader(name: $0.name, value: $0.value) }
            + [GmailHeader(name: "Message-ID", value: "<\(id)@demo.example>")]))
    }
  }
#endif
