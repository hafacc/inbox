import Foundation
import SwiftSoup

/// how a message that arrived or left encrypted stands on this device.
public enum LockState: String, Sendable, Hashable, Codable {
  /// decrypted.
  case open = "open"
  /// this device has no unlocked key yet ("Unlock encrypted mail").
  case locked = "locked"
  /// encrypted to a key this account doesn't have ("Can't open: encrypted to another key").
  case wrongKey = "wrong-key"
  /// damaged ("Can't open this encrypted message").
  case malformed = "malformed"
}

/// what the thread list shows for an encrypted thread once decrypted: its subject and the start
/// of its newest text.
public struct DecryptedPreview: Sendable, Hashable, Codable {
  /// decrypted subject.
  public let subject: String
  /// start of the newest decrypted text.
  public let snippet: String
  /// when the newest message arrived, epoch milliseconds.
  public let date: Int64

  /// make a preview from its fields.
  public init(subject: String, snippet: String, date: Int64 = 0) {
    self.subject = subject
    self.snippet = snippet
    self.date = date
  }
}

/// the lock and signature badge of an encrypted message.
public struct MessageLock: Sendable, Hashable, Codable {
  /// whether it could be read.
  public let state: LockState
  /// the signature result once open: `valid`, `invalid`, `unknown-key` or `unsigned`.
  public let signature: SignatureStatus?
  /// ``DecryptedMessage/mismatchedHeaders``: address headers shown from outside because the
  /// signature doesn't vouch for the inside.
  public let mismatched: [String]

  /// make a lock from its fields.
  public init(state: LockState, signature: SignatureStatus? = nil, mismatched: [String] = []) {
    self.state = state
    self.signature = signature
    self.mismatched = mismatched
  }
}

/// an encrypted message as the reader shows it: the Gmail message with its decrypted content
/// and protected headers in place, its snippet, and its lock badge.
public struct DecryptedMail: Sendable, Hashable {
  /// the message, decrypted content in `payload`, protected headers in place of the outer ones.
  public let message: GmailMessage
  /// the start of its text, plain.
  public let snippet: String
  /// its lock and signature badge.
  public let lock: MessageLock

  /// make a decrypted message from its fields.
  public init(message: GmailMessage, snippet: String, lock: MessageLock) {
    self.message = message
    self.snippet = snippet
    self.lock = lock
  }
}

// showing encrypted mail: spotting it, turning what decryptMessage gives into what the reader
// shows, and searching inside it (docs/pgp-contract.md "Reading", "Offline cache and search");
// a port of Android's core/pgp/Reading.kt.
extension Pgp {
  private static let pgpBlockStart = "-----BEGIN PGP MESSAGE-----"
  private static let snippetLength = 200
  /// the Gmail search that finds encrypted mail: PGP/MIME's `encrypted.asc` or an inline block.
  public static let encryptedMailQuery = "{filename:encrypted.asc \"BEGIN PGP MESSAGE\"}"
  /// the warning under the sender when inner address headers were set aside.
  public static let mismatchText =
    "The sender inside this encrypted message doesn't match its signature; showing the outside one."

  /// whether a Gmail message is encrypted: PGP/MIME by its top type or one of its direct parts'
  /// (a mailing list's footer wrapper), or inline PGP in a text part.
  public static func isEncryptedMessage(_ message: GmailMessage) -> Bool {
    guard let payload = message.payload else { return false }
    let encryptedType = { (part: GmailMessagePart) in
      part.mimeType?.lowercased() == "multipart/encrypted"
    }
    if encryptedType(payload) || (payload.parts ?? []).contains(where: encryptedType) {
      return true
    }
    var inline = false
    Mime.walkParts(payload.mimePart) { part, _ in
      if !inline, part.mimeType.lowercased() == "text/plain", let data = part.body?.data {
        inline = Mime.decodeBase64UrlText(data).contains(pgpBlockStart)
      }
    }
    return inline || (message.snippet ?? "").contains(pgpBlockStart)
  }

  /// the warning shown under the sender when the message's inner address headers were set aside
  /// because its signature doesn't vouch for them (``MessageLock/mismatched``), or nil.
  public static func mismatchWarning(_ lock: MessageLock) -> String? {
    lock.mismatched.isEmpty ? nil : mismatchText
  }

  private static func percentDecoded(_ text: String) -> [UInt8]? {
    let units = Array(text.utf8)
    var bytes: [UInt8] = []
    var index = 0
    while index < units.count {
      if units[index] == UInt8(ascii: "%") {
        guard index + 2 < units.count,
          let byte = UInt8(String(decoding: units[index + 1...index + 2], as: UTF8.self), radix: 16)
        else { return nil }
        bytes.append(byte)
        index += 3
      } else {
        bytes.append(units[index])
        index += 1
      }
    }
    return bytes
  }

  private static func partFilename(_ entity: MimeEntity) -> String? {
    let disposition = parseContentType(entity.header("Content-Disposition"))
    guard let raw = disposition.params["filename"] ?? entity.params["name"] else { return nil }
    if let extended = raw.wholeMatch(of: /([^']*)'[^']*'(.*)/) {
      let text = String(extended.output.2)
      let charset = extended.output.1.isEmpty ? "utf-8" : String(extended.output.1)
      return percentDecoded(text).map { bytes in Mime.decodeText(bytes, charset: charset) } ?? text
    } else {
      return decodeHeaderValue(raw)
    }
  }

  /// a decrypted MIME entity as Gmail's part tree, bodies decoded and inline, so the reader shows
  /// it like any message.
  public static func decryptedPayload(_ entity: MimeEntity, partId: String = "")
    -> GmailMessagePart
  {
    let multipart = entity.type.hasPrefix("multipart/")
    let data = multipart ? nil : decodedBody(entity)
    return GmailMessagePart(
      partId: partId, mimeType: entity.type,
      filename: multipart ? "" : partFilename(entity) ?? "",
      headers: entity.headers.filter { field in
        field.name.lowercased() != "content-transfer-encoding"
      }.map { field in GmailHeader(name: field.name, value: decodeHeaderValue(field.value)) },
      body: GmailPartBody(size: Int64(data?.count ?? 0), data: data.map(MimeEncoding.base64Url)),
      parts: entity.parts.enumerated().map { index, part in
        decryptedPayload(part, partId: partId.isEmpty ? "\(index)" : "\(partId).\(index)")
      })
  }

  /// the start of a message's text, for the collapsed header, the thread list and
  /// notifications.
  public static func snippetOf(_ body: MessageBody) -> String {
    let text =
      body.text ?? body.html.map { html in (try? SwiftSoup.parse(html).text()) ?? "" } ?? ""
    return String(trimmed(text.replacing(/\s+/, with: " ")).prefix(snippetLength))
  }

  private static func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static let protectedToHeader = [
    "from": "From", "to": "To", "cc": "Cc", "bcc": "Bcc", "reply-to": "Reply-To",
    "subject": "Subject", "date": "Date", "message-id": "Message-ID",
    "in-reply-to": "In-Reply-To", "references": "References",
  ]

  /// a message with its decrypted content in place of the encrypted body, and the protected
  /// headers (subject, people, threading) in place of the outer ones; Bcc and the rest stay as
  /// sent.
  public static func decryptedMessage(_ message: GmailMessage, _ decrypted: DecryptedMessage)
    -> GmailMessage
  {
    let outerHeaders = message.payload?.headers ?? []
    var inner = decryptedPayload(decrypted.entity)
    let protected = decrypted.protectedHeaders ?? [:]
    let replaced = Set(protected.keys.compactMap { name in protectedToHeader[name]?.lowercased() })
    let kept = outerHeaders.filter { header in
      let name = header.name.lowercased()
      return !replaced.contains(name) && !name.hasPrefix("content-")
    }
    let shown = protectedToHeader.keys.sorted().compactMap { name in
      protected[name].map { value in GmailHeader(name: protectedToHeader[name]!, value: value) }
    }
    let content = (inner.headers ?? []).filter { header in
      header.name.lowercased().hasPrefix("content-")
    }
    inner.headers = kept + shown + content
    var result = message
    result.payload = inner
    result.snippet = nil
    return result
  }

  /// a message as the reader shows it once decrypted (``decryptedMessage(_:_:)``), with its
  /// snippet and lock badge.
  public static func decryptedMail(_ message: GmailMessage, _ decrypted: DecryptedMessage)
    -> DecryptedMail
  {
    let shown = decryptedMessage(message, decrypted)
    let body = shown.payload.map { payload in Mime.extractBody(payload.mimePart) }
    return DecryptedMail(
      message: shown, snippet: body.map(snippetOf) ?? "",
      lock: MessageLock(
        state: .open, signature: decrypted.signature.status,
        mismatched: decrypted.mismatchedHeaders))
  }

  /// a message fetched as `raw` (`bytes` its decoded text), decrypted and as the reader shows it,
  /// parsing it once for both its outer headers and its content.
  ///
  /// Throws ``PgpError``.
  public static func decryptedRawMail(
    id: String, threadId: String?, labelIds: [String]?, bytes: [UInt8],
    decryptionKeys: [String], verificationKeys: [String]
  ) throws -> DecryptedMail {
    let outer = parseMime(bytes)
    let message = GmailMessage(
      id: id, threadId: threadId, labelIds: labelIds,
      payload: GmailMessagePart(
        mimeType: outer.type,
        headers: outer.headers.map { field in
          GmailHeader(name: field.name, value: decodeHeaderValue(field.value))
        }))
    let decrypted = try decryptMessage(
      outer, decryptionKeys: decryptionKeys, verificationKeys: verificationKeys)
    return decryptedMail(message, decrypted)
  }

  /// a message that couldn't be decrypted here, with its headers but no body, so the reader shows
  /// its reason instead of the ciphertext.
  public static func lockedMessage(_ message: GmailMessage) -> GmailMessage {
    var locked = message
    locked.snippet = ""
    locked.payload = message.payload.map { payload in
      GmailMessagePart(partId: payload.partId, mimeType: payload.mimeType, headers: payload.headers)
    }
    return locked
  }

  /// the second query an online search runs for encrypted mail.
  ///
  /// the user's operators without the free-text words, plus ``encryptedMailQuery``. Nil when the
  /// search has no free text (Gmail's own search already answers it).
  public static func encryptedSearchQuery(_ query: ParsedQuery) -> String? {
    if OfflineSearch.freeTerms(query.free).include.isEmpty {
      return nil
    } else {
      let operators = Search.gmailQueryText(query.chips, free: "")
      return [operators, encryptedMailQuery].filter { part in !part.isEmpty }.joined(separator: " ")
    }
  }

  /// whether a decrypted message (``decryptedMessage(_:_:)``) holds every free-text term of a
  /// search and none it excludes, case-insensitive, in its subject, text or addresses.
  public static func matchesDecrypted(_ query: ParsedQuery, _ message: GmailMessage) -> Bool {
    let terms = OfflineSearch.freeTerms(query.free)
    guard !terms.include.isEmpty, let payload = message.payload else { return false }
    let body = Mime.extractBody(payload.mimePart)
    var haystack = (payload.header("Subject") ?? "") + "\n" + (body.text ?? "") + "\n"
    if let html = body.html { haystack += (try? SwiftSoup.parse(html).text()) ?? "" }
    let people =
      Mime.parseAddressList(payload.header("To")) + Mime.parseAddressList(payload.header("Cc"))
      + [Mime.parseAddress(payload.header("From") ?? "")]
    for person in people { haystack += "\n\(person.name) \(person.email)" }
    let text = haystack.replacing(/\s+/, with: " ").lowercased()
    return terms.include.allSatisfy(text.contains) && !terms.exclude.contains(where: text.contains)
  }

  /// the values of every `Autocrypt` header of a message (format `full`).
  public static func autocryptValues(_ message: GmailMessage) -> [String] {
    (message.payload?.headers ?? []).filter { header in
      header.name.lowercased() == "autocrypt"
    }.map(\.value)
  }

  /// the sender's address of a message, lower-cased, or nil.
  public static func senderAddress(_ message: GmailMessage) -> String? {
    if let from = message.payload?.header("From") {
      let email = Mime.parseAddress(from).email
      return email.isEmpty ? nil : email
    } else {
      return nil
    }
  }
}
