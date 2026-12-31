import Foundation

/// a new key pair, both halves armored; the private key is not passphrase-protected (it is
/// sealed).
public struct PgpKeyPair: Sendable, Hashable {
  /// armored public key, what `users/{uid}.pgp.publicKey` holds.
  public let publicKey: String
  /// armored private key, unprotected: seal it before it leaves memory.
  public let privateKey: String
  /// primary key fingerprint, lower-case hex.
  public let fingerprint: String

  /// make a key pair from its halves.
  public init(publicKey: String, privateKey: String, fingerprint: String) {
    self.publicKey = publicKey
    self.privateKey = privateKey
    self.fingerprint = fingerprint
  }
}

// OpenPGP keys; a port of shared/src/pgp/keys.ts.
extension Pgp {
  /// make an OpenPGP key pair for an address.
  ///
  /// an EdDSA (Ed25519) primary key for signing and certifying, an ECDH Curve25519 subkey for
  /// encryption, in the v4 format with the "legacy" Curve25519 algorithm ids, which GnuPG,
  /// Thunderbird, Proton, Mailvelope and FlowCrypt all read. One user id, `name <address>` (just
  /// `<address>` when `name` is blank), no expiry.
  public static func generateKeyPair(address: String, name: String, date: Date = Date()) throws
    -> PgpKeyPair
  {
    try PgpNative.generateKey(
      name: name.trimmingCharacters(in: .whitespacesAndNewlines), address: address, date: date)
  }

  /// read every key in armored or binary data (a WKD answer is binary, keys.openpgp.org's
  /// armored), judged at `date`.
  public static func readKeys(_ data: [UInt8], date: Date = Date()) throws -> [PgpKey] {
    try PgpNative.inspectKeys(data, date: date)
  }

  /// read an armored public key; refuses private keys.
  public static func readPublicKey(_ armored: String, date: Date = Date()) throws -> PgpKey {
    guard let key = try readKeys(Array(armored.utf8), date: date).first, !key.isPrivate else {
      throw PgpInputError("expected a public key")
    }
    return key
  }

  /// read an unprotected armored private key (as unsealed).
  public static func readUnlockedPrivateKey(_ armored: String) throws -> PgpKey {
    guard let key = try readKeys(Array(armored.utf8)).first, key.isPrivate else {
      throw PgpInputError("expected a private key")
    }
    if key.isLocked { throw PgpInputError("the private key is locked") }
    return key
  }

  /// the fingerprint (lower-case hex) of an armored key, public or private.
  public static func fingerprintOf(_ armored: String) throws -> String {
    guard let key = try readKeys(Array(armored.utf8)).first else { throw PgpInputError("no key") }
    return key.fingerprint
  }

  /// armor key or message bytes (`PGP PUBLIC KEY BLOCK`, `PGP MESSAGE`…), with no headers.
  public static func armor(_ bytes: [UInt8], blockType: String) throws -> String {
    try PgpNative.armor(bytes, blockType: blockType)
  }

  /// the bytes inside the first armored block.
  public static func dearmor(_ armored: String) throws -> [UInt8] {
    try PgpNative.dearmor(armored)
  }

  /// the lower-cased address in a user id (`Name <a@b>` or a bare `a@b`), or nil.
  static func userIdAddress(_ userId: String) -> String? {
    let angled = userId.matches(of: /<([^<>]+)>/).last.map { match in
      String(match.output.1).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let trimmed = userId.trimmingCharacters(in: .whitespacesAndNewlines)
    let email = angled ?? (trimmed.wholeMatch(of: /[^\s<>@]+@[^\s<>@]+/) != nil ? trimmed : nil)
    if let address = email?.lowercased(), address.contains("@") {
      return address
    } else {
      return nil
    }
  }

  /// the lower-cased addresses in a key's user ids.
  public static func keyAddresses(_ key: PgpKey) -> [String] {
    key.userIds.compactMap(userIdAddress)
  }

  /// from keys found for an address, the one to encrypt to.
  ///
  /// a public key (private keys are refused) with a valid user id for that address, that can be
  /// encrypted to. Returns it armored, or nil.
  public static func pickKeyFor(_ keys: [PgpKey], address: String) -> String? {
    let wanted = PlainAddress.addressKey(address)
    for key in keys where !key.isPrivate && key.canEncrypt {
      guard key.certifiedUserIds.contains(where: { userId in userIdAddress(userId) == wanted })
      else { continue }
      if let armored = try? armor(key.binary, blockType: PgpNative.publicKeyBlock) {
        return armored
      }
    }
    return nil
  }
}
