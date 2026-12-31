import Foundation
import InboxPGP

/// an OpenPGP key as GopenPGP reads it (`InspectKeys` in `InboxCore/PGP`).
public struct PgpKey: Sendable, Hashable, Decodable {
  /// primary key fingerprint, lower-case hex.
  public let fingerprint: String
  /// key ids of the primary key, then its subkeys, lower-case hex.
  public let keyIds: [String]
  /// the primary key's OpenPGP algorithm id (22 is EdDSA legacy).
  public let algorithm: Int
  /// whether this is a private key.
  public let isPrivate: Bool
  /// whether any of its private keys is passphrase-protected.
  public let isLocked: Bool
  /// every user id, as written.
  public let userIds: [String]
  /// the user ids with a valid self-certification now, on a primary key that isn't revoked or
  /// expired.
  public let certifiedUserIds: [String]
  /// whether it can be encrypted to now.
  public let canEncrypt: Bool
  /// its packets, trust packets left out.
  public let binary: [UInt8]

  private enum CodingKeys: String, CodingKey {
    case fingerprint, keyIds, algorithm, userIds, certifiedUserIds, canEncrypt, binary
    case isPrivate = "private"
    case isLocked = "locked"
  }

  /// read a key from InspectKeys' JSON.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    fingerprint = try container.decode(String.self, forKey: .fingerprint)
    keyIds = try container.decode([String].self, forKey: .keyIds)
    algorithm = try container.decode(Int.self, forKey: .algorithm)
    isPrivate = try container.decode(Bool.self, forKey: .isPrivate)
    isLocked = try container.decode(Bool.self, forKey: .isLocked)
    userIds = try container.decode([String].self, forKey: .userIds)
    certifiedUserIds = try container.decode([String].self, forKey: .certifiedUserIds)
    canEncrypt = try container.decode(Bool.self, forKey: .canEncrypt)
    binary = [UInt8](try container.decode(Data.self, forKey: .binary))
  }
}

/// a signature check's outcome from GopenPGP.
struct NativeSignature {
  let status: String
  let keyId: String
}

/// the calls into `InboxCore/PGP`, so nothing else sees gomobile's types.
enum PgpNative {
  static let privateKeyBlock = "PGP PRIVATE KEY BLOCK"
  static let publicKeyBlock = "PGP PUBLIC KEY BLOCK"
  static let signatureBlock = "PGP SIGNATURE"

  private static func unixTime(_ date: Date) -> Int64 {
    Int64(date.timeIntervalSince1970.rounded(.down))
  }

  private static func failed(_ error: NSError?, _ what: String) -> PgpInputError {
    PgpInputError("\(what): \(error?.localizedDescription ?? "failed")")
  }

  static func generateKey(name: String, address: String, date: Date) throws -> PgpKeyPair {
    var error: NSError?
    guard let pair = InboxpgpGenerateKey(name, address, unixTime(date), &error) else {
      throw failed(error, "key generation")
    }
    return PgpKeyPair(
      publicKey: pair.publicKey, privateKey: pair.privateKey, fingerprint: pair.fingerprint)
  }

  static func inspectKeys(_ data: [UInt8], date: Date) throws -> [PgpKey] {
    var error: NSError?
    guard let json = InboxpgpInspectKeys(Data(data), unixTime(date), &error) else {
      throw failed(error, "not OpenPGP keys")
    }
    return try JSONDecoder().decode([PgpKey].self, from: json)
  }

  static func armor(_ data: [UInt8], blockType: String) throws -> String {
    var error: NSError?
    let armored = InboxpgpArmor(Data(data), blockType, &error)
    if let error { throw failed(error, "armor") }
    return armored
  }

  static func dearmor(_ armored: String) throws -> [UInt8] {
    var error: NSError?
    guard let data = InboxpgpDearmor(armored, &error) else { throw failed(error, "not armored") }
    return [UInt8](data)
  }

  private static func keyList(_ armoredKeys: [String]) throws -> InboxpgpKeyList {
    guard let list = InboxpgpEmptyKeyList() else { throw PgpInputError("no key list") }
    for key in armoredKeys { try list.add(Data(key.utf8)) }
    return list
  }

  static func encrypt(
    _ data: [UInt8], to recipients: [String], signers: [String], text: Bool, date: Date
  ) throws -> String {
    var error: NSError?
    let armored = InboxpgpEncrypt(
      Data(data), try keyList(recipients), try keyList(signers), text, unixTime(date), &error)
    if let error { throw failed(error, "encryption") }
    return armored
  }

  static func signDetached(_ data: [UInt8], signer: String, date: Date) throws -> String {
    var error: NSError?
    let armored = InboxpgpSignDetached(Data(data), try keyList([signer]), unixTime(date), &error)
    if let error { throw failed(error, "signing") }
    return armored
  }

  private static func pgpFailure(_ failure: String, _ detail: String) -> PgpError {
    PgpError(code: failure == InboxpgpFailureWrongKey ? .wrongKey : .malformed, message: detail)
  }

  /// decrypt a message: its literal data and the deciding signature; throws ``PgpError``.
  static func decrypt(
    _ message: [UInt8], decryptionKeys: [String], verificationKeys: [String]
  ) throws -> (data: [UInt8], signature: NativeSignature) {
    let decryption = try keyList(decryptionKeys)
    let verification = try keyList(verificationKeys)
    guard let result = InboxpgpDecrypt(Data(message), decryption, verification) else {
      throw PgpError(code: .malformed, message: "no result")
    }
    if !result.failure.isEmpty { throw pgpFailure(result.failure, result.detail) }
    return (
      [UInt8](result.data ?? Data()), NativeSignature(status: result.status, keyId: result.keyID)
    )
  }

  /// check a detached signature; throws ``PgpError`` when it isn't one.
  static func verifyDetached(
    _ data: [UInt8], signature: [UInt8], verificationKeys: [String]
  ) throws -> NativeSignature {
    let verification = try keyList(verificationKeys)
    guard let result = InboxpgpVerifyDetached(Data(data), Data(signature), verification) else {
      throw PgpError(code: .malformed, message: "no result")
    }
    if !result.failure.isEmpty { throw pgpFailure(result.failure, result.detail) }
    return NativeSignature(status: result.status, keyId: result.keyID)
  }

  static func argon2id(
    password: [UInt8], salt: [UInt8], memoryKiB: Int, iterations: Int, parallelism: Int
  ) -> [UInt8] {
    [UInt8](
      InboxpgpArgon2id(Data(password), Data(salt), memoryKiB, iterations, parallelism) ?? Data())
  }
}
