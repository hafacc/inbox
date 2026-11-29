import Foundation

/// which message of an encrypted send this is.
public enum EncryptedSendKind: String, Sendable, Hashable, Codable {
  /// goes to To and Cc.
  case main = "main"
  /// one Bcc recipient's copy.
  case bcc = "bcc"
}

/// one message of an encrypted send: its own draft and outbox doc.
public struct EncryptedSend: Sendable, Hashable {
  /// main message or Bcc copy.
  public let kind: EncryptedSendKind
  /// `To` for `buildMime`.
  public let to: [Mailbox]
  /// `Cc` for `buildMime`.
  public let cc: [Mailbox]
  /// `Bcc` for `buildMime`: empty for the main message, the one recipient for a copy.
  public let bcc: [Mailbox]
  /// addresses (``PlainAddress/addressKey(_:)`` form) whose keys it is encrypted to, besides
  /// the sender's own.
  public let encryptTo: [String]

  /// make a planned message from its fields.
  public init(
    kind: EncryptedSendKind, to: [Mailbox], cc: [Mailbox], bcc: [Mailbox], encryptTo: [String]
  ) {
    self.kind = kind
    self.to = to
    self.cc = cc
    self.bcc = bcc
    self.encryptTo = encryptTo
  }
}

// splitting an encrypted send with Bcc; a port of shared/src/pgp/send-plan.ts.
extension Pgp {
  private static func uniqueKeys(_ people: [Mailbox], skip: String) -> [String] {
    var keys: [String] = []
    for person in people {
      let key = PlainAddress.addressKey(person.email)
      if key != skip && !keys.contains(key) { keys.append(key) }
    }
    return keys
  }

  /// plan the messages of an encrypted send the way Thunderbird does, so no recipient learns who
  /// was Bcc'd (an OpenPGP message names the key ids it is encrypted to).
  ///
  /// the main message for To and Cc (when either has anyone), then one copy per Bcc address in
  /// order, each encrypted to that recipient alone. A Bcc address also in To or Cc gets no copy; a
  /// repeated one gets one. The sender's own key is left out of `encryptTo` everywhere; the caller
  /// adds it.
  public static func planEncryptedSends(
    from: String, to: [Mailbox], cc: [Mailbox], bcc: [Mailbox]
  ) -> [EncryptedSend] {
    let sender = PlainAddress.addressKey(from)
    let visible = Set((to + cc).map { person in PlainAddress.addressKey(person.email) })
    var sends: [EncryptedSend] = []
    if !visible.isEmpty {
      sends.append(
        EncryptedSend(
          kind: .main, to: to, cc: cc, bcc: [], encryptTo: uniqueKeys(to + cc, skip: sender)))
    }
    var copied: Set<String> = []
    for person in bcc {
      let key = PlainAddress.addressKey(person.email)
      if visible.contains(key) || !copied.insert(key).inserted { continue }
      sends.append(
        EncryptedSend(
          kind: .bcc, to: to, cc: cc, bcc: [person], encryptTo: key == sender ? [] : [key]))
    }
    return sends
  }
}
