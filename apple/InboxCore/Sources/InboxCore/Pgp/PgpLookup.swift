import Foundation

/// why a message will or won't be encrypted.
public enum EncryptionReason: String, Sendable, Hashable, Codable, CaseIterable {
  /// encrypt.
  case encrypt = "encrypt"
  /// from isn't an @hafa.cc address.
  case notEncryptingSender = "not-encrypting-sender"
  /// nobody to send to yet.
  case noRecipients = "no-recipients"
  /// some recipients have no key.
  case missingKeys = "missing-keys"
  /// everyone has a key, but the account has none of its own.
  case noOwnKey = "no-own-key"
}

/// whether to encrypt a message, and which recipients (lower-cased) lack a key.
public struct EncryptionDecision: Sendable, Hashable {
  /// whether to encrypt.
  public let encrypt: Bool
  /// why.
  public let reason: EncryptionReason
  /// recipients (lower-cased) with no key.
  public let missing: [String]
  /// goes as is from @hafa.cc though a recipient has a key (`missingKeys` or `noOwnKey`).
  public let warn: Bool

  /// make a decision from its fields.
  public init(encrypt: Bool, reason: EncryptionReason, missing: [String], warn: Bool = false) {
    self.encrypt = encrypt
    self.reason = reason
    self.missing = missing
    self.warn = warn
  }
}

/// a parsed `Autocrypt` header (Autocrypt Level 1).
public struct AutocryptHeader: Sendable, Hashable {
  /// the sender address it is for, lower-cased.
  public let addr: String
  /// `mutual` when the sender asks for encryption by default, else `nopreference`.
  public let preferEncrypt: String
  /// the public key, binary OpenPGP.
  public let keydata: [UInt8]
}

// key lookup and the encrypt-iff rule; a port of shared/src/pgp/lookup.ts and autocrypt.ts.
extension Pgp {
  /// the domain whose mail may be encrypted (mail from other addresses always goes as is).
  public static let encryptingDomain = "hafa.cc"
  /// characters per space-separated piece of `keydata`, so the header can be folded at the
  /// spaces.
  public static let keydataChunk = 64

  /// keys.openpgp.org's lookup by (verified) address; answers armored, 404 when unknown.
  public static func vksUrl(_ address: String) -> String {
    "https://keys.openpgp.org/vks/v1/by-email/"
      + encodeUriComponent(address.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  /// the key to use from a lookup answer (WKD binary, keys.openpgp.org armored, or an Autocrypt
  /// header's key data) for an address.
  ///
  /// armored, or nil when the answer has no public key with that address that can be encrypted to.
  /// Never throws on bad data.
  public static func keyFromAnswer(_ data: [UInt8], address: String, date: Date = Date())
    -> String?
  {
    if let keys = try? readKeys(data, date: date) {
      return pickKeyFor(keys, address: address)
    } else {
      return nil
    }
  }

  /// ``keyFromAnswer(_:address:date:)`` for text answers.
  public static func keyFromAnswer(_ text: String, address: String, date: Date = Date())
    -> String?
  {
    keyFromAnswer(Array(text.utf8), address: address, date: date)
  }

  /// decide whether to encrypt.
  ///
  /// only mail from an `@hafa.cc` address, only when every recipient (To, Cc and Bcc) has a key,
  /// and only when the account has its own key (`hasOwnKey`; without it the reason is
  /// ``EncryptionReason/noOwnKey``). `keys` maps lower-cased addresses to an armored key, or nil /
  /// absent when none was found.
  public static func encryptionDecision(
    from: String, recipients: [String], keys: [String: String?], hasOwnKey: Bool = true
  ) -> EncryptionDecision {
    guard (try? splitAddress(from).domain) == encryptingDomain else {
      return EncryptionDecision(encrypt: false, reason: .notEncryptingSender, missing: [])
    }
    var unique: [String] = []
    for recipient in recipients.map(PlainAddress.addressKey) where !unique.contains(recipient) {
      unique.append(recipient)
    }
    if unique.isEmpty {
      return EncryptionDecision(encrypt: false, reason: .noRecipients, missing: [])
    } else {
      let missing = unique.filter { address in (keys[address] ?? nil)?.isEmpty ?? true }
      if !missing.isEmpty {
        return EncryptionDecision(
          encrypt: false, reason: .missingKeys, missing: missing,
          warn: missing.count < unique.count)
      } else if !hasOwnKey {
        return EncryptionDecision(encrypt: false, reason: .noOwnKey, missing: [], warn: true)
      } else {
        return EncryptionDecision(encrypt: true, reason: .encrypt, missing: [])
      }
    }
  }

  /// the value of the `Autocrypt` header for outgoing mail.
  ///
  /// `addr=<address>; prefer-encrypt=mutual; keydata=<base64>`, the key data split into
  /// ``keydataChunk``-character pieces joined by spaces. Pass it to `buildMime` in `extraHeaders`.
  public static func autocryptHeaderValue(address: String, publicKey: String) throws -> String {
    // re-serialized for transfer, so packets only a keyring keeps (trust packets) are left out.
    let encoded = Array(toBase64(try readPublicKey(publicKey).binary))
    let chunks = stride(from: 0, to: encoded.count, by: keydataChunk).map { start in
      String(encoded[start..<min(start + keydataChunk, encoded.count)])
    }
    return "addr=\(PlainAddress.addressKey(address)); prefer-encrypt=mutual; keydata="
      + chunks.joined(separator: " ")
  }

  private static let knownAttributes: Set<String> = ["addr", "prefer-encrypt", "keydata"]

  /// read an `Autocrypt` header value (unfolded).
  ///
  /// Nil when it isn't valid: `addr` or `keydata` missing, keydata not base64, or an attribute this
  /// version doesn't know that doesn't start with `_`. Whether `addr` matches the message's `From`
  /// is ``autocryptFor(_:fromAddress:)``'s check.
  public static func parseAutocrypt(_ value: String) -> AutocryptHeader? {
    var attributes: [String: String] = [:]
    for piece in value.split(separator: ";", omittingEmptySubsequences: false) {
      if piece.allSatisfy(\.isWhitespace) { continue }
      guard let equals = piece.firstIndex(of: "="), equals != piece.startIndex else { return nil }
      let name = piece[..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
      if attributes[name] != nil { return nil }
      attributes[name] = piece[piece.index(after: equals)...].trimmingCharacters(
        in: .whitespacesAndNewlines)
    }
    if attributes.keys.contains(where: { name in
      !knownAttributes.contains(name) && !name.hasPrefix("_")
    }) {
      return nil
    }
    guard let addr = attributes["addr"].map(PlainAddress.addressKey), !addr.isEmpty,
      let keydataText = attributes["keydata"], !keydataText.isEmpty,
      let keydata = try? fromBase64(keydataText), !keydata.isEmpty
    else { return nil }
    return AutocryptHeader(
      addr: addr,
      preferEncrypt: attributes["prefer-encrypt"] == "mutual" ? "mutual" : "nopreference",
      keydata: keydata)
  }

  /// the Autocrypt header that applies to a message: of the `Autocrypt` values given, the one
  /// whose `addr` is the `From` address; nil when none or more than one (the spec ignores both).
  public static func autocryptFor(_ values: [String], fromAddress: String) -> AutocryptHeader? {
    let from = PlainAddress.addressKey(fromAddress)
    let matching = values.compactMap(parseAutocrypt).filter { header in header.addr == from }
    return matching.count == 1 ? matching[0] : nil
  }
}
