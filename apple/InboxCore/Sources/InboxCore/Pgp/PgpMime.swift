import Foundation

/// why an encrypted message couldn't be opened.
public enum PgpErrorCode: String, Sendable, Hashable, Codable {
  /// not PGP/MIME and no inline PGP block.
  case notEncrypted = "not-encrypted"
  /// encrypted, but to none of the keys given ("Can't open: encrypted to another key").
  case wrongKey = "wrong-key"
  /// damaged or not OpenPGP.
  case malformed = "malformed"
}

/// an encrypted message couldn't be opened.
public struct PgpError: Error, Sendable, Hashable, CustomStringConvertible {
  /// why.
  public let code: PgpErrorCode
  /// what went wrong, for logs.
  public let message: String

  /// make an error from its code and message.
  public init(code: PgpErrorCode, message: String) {
    self.code = code
    self.message = message
  }

  /// the code and message.
  public var description: String { "\(code.rawValue): \(message)" }
}

/// a message split for PGP/MIME: the outer header lines and the part to encrypt.
public struct ProtectedParts: Sendable, Hashable {
  /// outer header fields, folded, without the multipart/encrypted Content-Type.
  public let outerHeaders: [String]
  /// the cryptographic payload: content headers, protected headers, `HP-Outer`s, then the body.
  public let inner: String

  /// make the parts from their fields.
  public init(outerHeaders: [String], inner: String) {
    self.outerHeaders = outerHeaders
    self.inner = inner
  }
}

/// how a message is encrypted.
public enum EncryptionKind: String, Sendable, Hashable, Codable {
  /// PGP/MIME (RFC 3156).
  case pgpMime = "pgp-mime"
  /// an inline armored block in the body.
  case inline = "inline"
}

/// signature check result.
public enum SignatureStatus: String, Sendable, Hashable, Codable {
  /// signed by one of the verification keys, and it checks out.
  case valid = "valid"
  /// signed by one of the verification keys, and it doesn't check out (show a warning).
  case invalid = "invalid"
  /// signed by a key we don't have for the sender.
  case unknownKey = "unknown-key"
  /// not signed.
  case unsigned = "unsigned"
}

/// the sender's signature: its result and the signing key id (hex), or nil when unsigned.
public struct SignatureResult: Sendable, Hashable {
  /// the result.
  public let status: SignatureStatus
  /// signing key id, hex; nil when unsigned.
  public let keyId: String?

  /// make a result from its fields.
  public init(status: SignatureStatus, keyId: String?) {
    self.status = status
    self.keyId = keyId
  }
}

/// a decrypted message.
public struct DecryptedMessage: Sendable, Hashable {
  /// how it was encrypted.
  public let kind: EncryptionKind
  /// the decrypted content: the inner MIME entity, or for inline PGP a text/plain entity.
  public let entity: MimeEntity
  /// protected headers from inside, names lower-case, values decoded (`subject`, `from`, `to`,
  /// `cc`, `reply-to`, `date`, `message-id`, `in-reply-to`, `references`, and in a Bcc copy `bcc`);
  /// nil when there are none.
  ///
  /// Show these instead of the outer ones.
  ///
  /// The address headers (``Pgp/addressHeaders``) come from inside only when the signature is
  /// valid and the signing key has a user id for the inner From address; otherwise each holds
  /// the outer header's decoded value (left out when there is none outside).
  public let protectedHeaders: [String: String]?
  /// address headers (lower-case names) whose inner value differed from the outer one and was
  /// not used because the signature doesn't vouch for it; empty when none (show a warning when
  /// not).
  public let mismatchedHeaders: [String]
  /// the sender's signature.
  public let signature: SignatureResult

  /// make a decrypted message from its fields.
  public init(
    kind: EncryptionKind, entity: MimeEntity, protectedHeaders: [String: String]?,
    mismatchedHeaders: [String], signature: SignatureResult
  ) {
    self.kind = kind
    self.entity = entity
    self.protectedHeaders = protectedHeaders
    self.mismatchedHeaders = mismatchedHeaders
    self.signature = signature
  }
}

// PGP/MIME (RFC 3156) with protected headers; a port of shared/src/pgp/pgp-mime.ts.
extension Pgp {
  /// outer `Subject` of an encrypted message; the real one travels inside.
  public static let obscuredSubject = "..."
  /// headers copied into the encrypted part (and, but for Subject, kept outside too); never Bcc.
  public static let protectedHeaderNames = [
    "From", "To", "Cc", "Reply-To", "Subject", "Date", "Message-ID", "In-Reply-To", "References",
  ]
  /// preamble of the multipart/encrypted body, for readers that can't decrypt.
  public static let pgpMimePreamble =
    "This is an OpenPGP/MIME encrypted message (RFC 4880 and 3156)"
  /// protected headers that name people: taken from inside only under a matching valid
  /// signature.
  public static let addressHeaders = ["from", "reply-to", "to", "cc"]

  private static let protectedNames = Set(protectedHeaderNames.map { name in name.lowercased() })
  private static let bccCopyHidden: Set<String> = ["to", "cc"]
  private static let inlineBegin = "-----BEGIN PGP MESSAGE-----"
  private static let inlineEnd = "-----END PGP MESSAGE-----"
  private static let crlf = MimeEncoding.crlf

  /// split a message built by ``ComposeMime/buildMime(_:timeZone:)`` for encryption.
  ///
  /// protected headers follow the style of RFC 9788 and the older `protected-headers="v1"` that
  /// Thunderbird and Proton read: outside, every header but the `Content-*` ones with `Subject`
  /// replaced by ``obscuredSubject``; inside, the `Content-*` headers (the Content-Type gaining
  /// `protected-headers="v1"` and `hp="cipher"`), the ``protectedHeaderNames`` present as written
  /// (never Bcc), one `HP-Outer` per protected header also outside, then a blank line and the
  /// original body.
  ///
  /// With `bccCopy` (a Bcc recipient's copy, ``planEncryptedSends(from:to:cc:bcc:)``), `To` and
  /// `Cc` are left outside (so delivery goes to the `Bcc` recipient alone, and they get no
  /// `HP-Outer`), and `Bcc` goes inside too, in its place among the protected headers.
  public static func protectedParts(_ mime: String, bccCopy: Bool = false) throws -> ProtectedParts
  {
    let bytes = Array(mime.utf8)
    guard let blank = blankLine(bytes, from: 0, to: bytes.count) else {
      throw PgpInputError("message has no body")
    }
    let fields = parseHeaderFields(String(decoding: bytes[..<blank.lowerBound], as: UTF8.self))
    let body = String(decoding: bytes[blank.upperBound...], as: UTF8.self)
    let isContent = { (field: HeaderField) in field.name.lowercased().hasPrefix("content-") }
    let content = fields.filter(isContent)
    let headers = fields.filter { field in !isContent(field) }
    let outerIndexes = headers.indices.filter { index in
      !(bccCopy && bccCopyHidden.contains(headers[index].name.lowercased()))
    }
    let outerHeaders = outerIndexes.map { index in
      headers[index].name.lowercased() == "subject"
        ? "Subject: \(obscuredSubject)" : headers[index].text
    }
    let insideNames = bccCopy ? protectedNames.union(["bcc"]) : protectedNames
    let contentTypeIndex = content.firstIndex { field in field.name.lowercased() == "content-type" }
    let contentTypeValue = contentTypeIndex.map { index in content[index].value }
    let innerContent =
      [
        MimeEncoding.foldHeader(
          "Content-Type",
          "\(contentTypeValue ?? "text/plain; charset=UTF-8"); protected-headers=\"v1\"; hp=\"cipher\""
        )
      ]
      + content.indices.filter { index in index != contentTypeIndex }.map { index in
        content[index].text
      }
    let keptIndexes = headers.indices.filter { index in
      insideNames.contains(headers[index].name.lowercased())
    }
    let hpOuter = keptIndexes.filter { index in
      protectedNames.contains(headers[index].name.lowercased()) && outerIndexes.contains(index)
    }.map { index in
      let field = headers[index]
      let value = field.name.lowercased() == "subject" ? obscuredSubject : field.value
      return MimeEncoding.foldHeader("HP-Outer", "\(field.name): \(value)")
    }
    let innerLines =
      innerContent + keptIndexes.map { index in headers[index].text } + hpOuter + ["", body]
    return ProtectedParts(outerHeaders: outerHeaders, inner: innerLines.joined(separator: crlf))
  }

  /// the whole PGP/MIME message (RFC 3156 §4) around an armored OpenPGP message.
  public static func assemblePgpMime(outerHeaders: [String], armored: String, boundary: String)
    -> String
  {
    let delimiter = "=_\(boundary)_enc"
    var armoredLines = crlfLines(armored)
    while armoredLines.hasSuffix(crlf) { armoredLines.removeLast() }
    let lines =
      outerHeaders + [
        MimeEncoding.foldHeader(
          "Content-Type",
          "multipart/encrypted; protocol=\"application/pgp-encrypted\"; boundary=\"\(delimiter)\""),
        "",
        pgpMimePreamble,
        "--\(delimiter)",
        "Content-Type: application/pgp-encrypted",
        "Content-Description: PGP/MIME version identification",
        "",
        "Version: 1",
        "",
        "--\(delimiter)",
        "Content-Type: application/octet-stream; name=\"encrypted.asc\"",
        "Content-Description: OpenPGP encrypted message",
        "Content-Disposition: inline; filename=\"encrypted.asc\"",
        "",
        armoredLines,
        "--\(delimiter)--",
        "",
      ]
    return lines.joined(separator: crlf)
  }

  /// sign and encrypt data to the given keys as one armored OpenPGP message (SEIPD v1, AES-256,
  /// no compression), signed inside by each of `signingKeys` in order.
  static func encryptAndSign(
    _ data: [UInt8], encryptionKeys: [String], signingKeys: [String], text: Bool = false,
    date: Date
  ) throws -> String {
    for key in encryptionKeys where !(try readPublicKey(key, date: date)).canEncrypt {
      throw PgpInputError("a key can't be encrypted to")
    }
    for key in signingKeys { _ = try readUnlockedPrivateKey(key) }
    return try PgpNative.encrypt(
      data, to: encryptionKeys, signers: signingKeys, text: text, date: date)
  }

  /// an armored detached binary signature over data, made at `date`.
  static func detachedSignature(_ data: [UInt8], signingKey: String, date: Date) throws -> String {
    try PgpNative.signDetached(data, signer: signingKey, date: date)
  }

  /// encrypt and sign a built message as PGP/MIME (RFC 3156, signed and encrypted in one
  /// OpenPGP message, §6.2) with protected headers (``protectedParts(_:bccCopy:)``).
  ///
  /// `encryptionKeys` are armored public keys of every recipient (To, Cc and Bcc) **and the
  /// sender's own**, so the Sent copy and the draft stay readable. `signingKey` is the sender's
  /// unlocked private key, armored. `boundary` is a fresh random token
  /// (``MimeEncoding/randomBoundary()``). `bccCopy` is passed to
  /// ``protectedParts(_:bccCopy:)``.
  ///
  /// ```swift
  /// let mime = try ComposeMime.buildMime(input)
  /// let encrypted = try Pgp.encryptMime(
  ///   mime, encryptionKeys: recipientKeys + [publicKey], signingKey: privateKey,
  ///   boundary: MimeEncoding.randomBoundary())
  /// ```
  public static func encryptMime(
    _ mime: String, encryptionKeys: [String], signingKey: String, boundary: String,
    date: Date = Date(), bccCopy: Bool = false
  ) throws -> String {
    let parts = try protectedParts(mime, bccCopy: bccCopy)
    let armored = try encryptAndSign(
      Array(parts.inner.utf8), encryptionKeys: encryptionKeys, signingKeys: [signingKey],
      date: date)
    return assemblePgpMime(outerHeaders: parts.outerHeaders, armored: armored, boundary: boundary)
  }

  private static func isPgpMime(_ entity: MimeEntity) -> Bool {
    entity.type == "multipart/encrypted"
      && (entity.params["protocol"] ?? "").lowercased() == "application/pgp-encrypted"
  }

  /// the PGP/MIME entity of a message: the root, or one of its direct children when a mailing
  /// list wrapped it in a multipart/mixed with a footer; nil when neither is.
  private static func pgpMimeEntity(_ entity: MimeEntity) -> MimeEntity? {
    if isPgpMime(entity) {
      entity
    } else if entity.type.hasPrefix("multipart/") {
      entity.parts.first(where: isPgpMime)
    } else {
      nil
    }
  }

  private static func inlinePart(_ entity: MimeEntity) -> MimeEntity? {
    walk(entity).first { part in
      part.type == "text/plain"
        && !(part.header("Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false)
        && decodedText(part).contains(inlineBegin)
    }
  }

  /// whether a parsed message is encrypted, and how; nil when it isn't.
  public static func encryptionKind(_ entity: MimeEntity) -> EncryptionKind? {
    if pgpMimeEntity(entity) != nil {
      .pgpMime
    } else if inlinePart(entity) != nil {
      .inline
    } else {
      nil
    }
  }

  /// the one address in a From value (`Name <a@b>` or `a@b`), lower-case, or nil.
  private static func soleAddress(_ value: String) -> String? {
    let bracketed = value.matches(of: /<([^<>]*)>/)
    if bracketed.count <= 1 {
      let address = PlainAddress.addressKey(
        bracketed.first.map { match in String(match.output.1) } ?? value)
      return address.wholeMatch(of: /[^\s@,;<>]+@[^\s@,;<>]+/) != nil ? address : nil
    } else {
      return nil
    }
  }

  private static func signer(_ keyId: String, in keys: [PgpKey]) -> PgpKey? {
    keys.first { key in key.keyIds.contains(keyId.lowercased()) }
  }

  /// whether the signature is valid and made by a key with a user id for the inner From
  /// address.
  private static func vouchesForFrom(
    _ signature: SignatureResult, inner: [String: String], verificationKeys: [PgpKey]
  ) -> Bool {
    guard signature.status == .valid, let keyId = signature.keyId,
      let from = soleAddress(inner["from"] ?? ""), let key = signer(keyId, in: verificationKeys)
    else { return false }
    return keyAddresses(key).contains(from)
  }

  private static func sameValue(_ first: String?, _ second: String?) -> Bool {
    let normalize = { (value: String?) in
      value.map { text in trimmed(text.replacing(/\s+/, with: " ")) }
    }
    return normalize(first) == normalize(second)
  }

  private static func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// the protected headers to show: the inner ones, but the address headers from outside unless
  /// the signature vouches for the inner From.
  private static func trustedHeaders(
    _ inner: [String: String]?, outer: MimeEntity, signature: SignatureResult,
    verificationKeys: [PgpKey]
  ) -> (headers: [String: String]?, mismatched: [String]) {
    guard let inner else { return (nil, []) }
    if vouchesForFrom(signature, inner: inner, verificationKeys: verificationKeys) {
      return (inner, [])
    }
    var headers = inner
    var mismatched: [String] = []
    for name in addressHeaders {
      let outerValue = outer.header(name).map(decodeHeaderValue)
      if inner[name] != nil && !sameValue(inner[name], outerValue) { mismatched.append(name) }
      if outerValue == nil {
        headers[name] = nil
      } else if inner[name] != nil {
        headers[name] = outerValue
      }
    }
    return (headers, mismatched)
  }

  private static func protectedHeaders(of entity: MimeEntity) -> [String: String]? {
    var found: [String: String] = [:]
    for field in entity.headers {
      let name = field.name.lowercased()
      if protectedNames.contains(name) || name == "bcc", found[name] == nil {
        found[name] = decodeHeaderValue(field.value)
      }
    }
    return found.isEmpty ? nil : found
  }

  private static func signatureResult(_ native: NativeSignature) -> SignatureResult {
    let status = SignatureStatus(rawValue: native.status) ?? .invalid
    return SignatureResult(status: status, keyId: native.keyId.isEmpty ? nil : native.keyId)
  }

  private static func openArmored(
    _ armored: String, decryptionKeys: [String], verificationKeys: [String]
  ) throws -> (data: [UInt8], signature: SignatureResult) {
    let opened = try PgpNative.decrypt(
      Array(armored.utf8), decryptionKeys: decryptionKeys, verificationKeys: verificationKeys)
    return (opened.data, signatureResult(opened.signature))
  }

  private static func isPgpSigned(_ entity: MimeEntity) -> Bool {
    entity.type == "multipart/signed"
      && (entity.params["protocol"] ?? "").lowercased() == "application/pgp-signature"
  }

  /// bytes with every line break (CRLF or LF) written CRLF, as signed text is hashed.
  private static func canonical(_ bytes: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    for byte in bytes {
      if byte == UInt8(ascii: "\n") && out.last != UInt8(ascii: "\r") {
        out.append(UInt8(ascii: "\r"))
      }
      out.append(byte)
    }
    return out
  }

  /// check a multipart/signed (RFC 3156 §5) entity against the sender's keys.
  private static func verifySigned(_ entity: MimeEntity, verificationKeys: [String]) throws
    -> (entity: MimeEntity, signature: SignatureResult)
  {
    guard entity.parts.count >= 2 else {
      throw PgpError(code: .malformed, message: "multipart/signed without two parts")
    }
    let content = entity.parts[0]
    let signature = try PgpNative.verifyDetached(
      canonical(content.raw), signature: Array(decodedText(entity.parts[1]).utf8),
      verificationKeys: verificationKeys)
    return (content, signatureResult(signature))
  }

  /// decrypt a message as Gmail's `raw` gives it (bytes).
  ///
  /// PGP/MIME, or inline PGP in a text/plain part from older clients. `decryptionKeys`: the
  /// account's unlocked private key(s), armored. `verificationKeys`: the keys we have for the
  /// sender (from Autocrypt, WKD or keys.openpgp.org); empty gives `unknownKey` for a signed
  /// message. A PGP/MIME message signed inside as multipart/signed (RFC 3156 §6.1) is unwrapped and
  /// that signature checked. The multipart/encrypted may be the root or a direct child of it (a
  /// mailing list's footer wrapper). Address headers in ``DecryptedMessage/protectedHeaders`` are
  /// the inner ones only under a signature that vouches for the inner From. Throws ``PgpError``, or
  /// ``PgpInputError`` for a key that can't be read.
  ///
  /// ```swift
  /// let opened = try Pgp.decryptMessage(
  ///   Mime.decodeBase64Url(raw.raw), decryptionKeys: [privateKey],
  ///   verificationKeys: senderKeys)
  /// ```
  public static func decryptMessage(
    _ raw: [UInt8], decryptionKeys: [String], verificationKeys: [String]
  ) throws -> DecryptedMessage {
    try decryptMessage(
      parseMime(raw), decryptionKeys: decryptionKeys, verificationKeys: verificationKeys)
  }

  /// ``decryptMessage(_:decryptionKeys:verificationKeys:)`` on a message already parsed.
  static func decryptMessage(
    _ outer: MimeEntity, decryptionKeys: [String], verificationKeys: [String]
  ) throws -> DecryptedMessage {
    for key in decryptionKeys { _ = try readUnlockedPrivateKey(key) }
    let publicKeys = try verificationKeys.map { key in try readPublicKey(key) }
    if let encrypted = pgpMimeEntity(outer) {
      guard encrypted.parts.count >= 2 else {
        throw PgpError(code: .malformed, message: "multipart/encrypted without a payload")
      }
      let opened = try openArmored(
        decodedText(encrypted.parts[1]), decryptionKeys: decryptionKeys,
        verificationKeys: verificationKeys)
      var entity = parseMime(opened.data)
      var signature = opened.signature
      if isPgpSigned(entity) && signature.status == .unsigned {
        (entity, signature) = try verifySigned(entity, verificationKeys: verificationKeys)
      }
      let trusted = trustedHeaders(
        protectedHeaders(of: entity), outer: outer, signature: signature,
        verificationKeys: publicKeys)
      return DecryptedMessage(
        kind: .pgpMime, entity: entity, protectedHeaders: trusted.headers,
        mismatchedHeaders: trusted.mismatched, signature: signature)
    }
    guard let part = inlinePart(outer), let block = inlineBlock(decodedText(part)) else {
      throw PgpError(code: .notEncrypted, message: "not encrypted")
    }
    let opened = try openArmored(
      block, decryptionKeys: decryptionKeys, verificationKeys: verificationKeys)
    let text = String(bytes: opened.data, encoding: .utf8) ?? bytesToBinary(opened.data)
    let synthetic = parseMime(
      Array("Content-Type: text/plain; charset=utf-8\(crlf)\(crlf)".utf8) + Array(text.utf8))
    return DecryptedMessage(
      kind: .inline, entity: synthetic, protectedHeaders: nil, mismatchedHeaders: [],
      signature: opened.signature)
  }

  /// the first armored message block in text.
  private static func inlineBlock(_ text: String) -> String? {
    guard let begin = text.range(of: inlineBegin),
      let finish = text.range(of: inlineEnd, range: begin.upperBound..<text.endIndex)
    else { return nil }
    return String(text[begin.lowerBound..<finish.upperBound])
  }
}
