import CryptoKit
import Foundation

/// unsealing failed: wrong secret, or a damaged or unknown sealed value.
public struct SealError: Error, Sendable, Hashable, CustomStringConvertible {
  /// what went wrong.
  public let description: String

  /// an error saying what went wrong.
  public init(_ description: String) {
    self.description = description
  }
}

// sealing a private key under a 32-byte secret; a port of shared/src/pgp/seal.ts.
extension Pgp {
  /// length in bytes of the secret a seal is made with (a passkey's PRF output, or the Argon2id
  /// output).
  public static let sealSecretLength = 32
  /// format version, the first byte of every sealed value.
  public static let sealVersion: UInt8 = 1
  /// HKDF `info`, binding the derived key to this use.
  public static let sealInfo = "inbox.hafa.cc/pgp-seal/v1"
  /// AES-GCM nonce length in bytes.
  public static let sealIvLength = 12
  private static let sealTagLength = 16

  private static func sealKey(_ secret: [UInt8]) throws(SealError) -> SymmetricKey {
    guard secret.count == sealSecretLength else {
      throw SealError("the secret must be \(sealSecretLength) bytes")
    }
    return HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: secret), salt: Data(), info: Data(sealInfo.utf8),
      outputByteCount: 32)
  }

  /// seal text (an armored private key) under a 32-byte secret.
  ///
  /// Key: HKDF-SHA256 of the secret with an empty salt and ``sealInfo``, used as an AES-256-GCM
  /// key. Result: base64 of ``sealVersion`` (one byte), the 12-byte nonce, then the ciphertext
  /// with its 16-byte tag; no associated data. `iv` is for test vectors only; leave it out.
  public static func seal(
    _ secret: [UInt8], _ plaintext: String, iv: [UInt8] = randomBytes(sealIvLength)
  ) throws(SealError) -> String {
    guard iv.count == sealIvLength, let nonce = try? AES.GCM.Nonce(data: iv) else {
      throw SealError("bad nonce length")
    }
    let key = try sealKey(secret)
    guard let box = try? AES.GCM.seal(Data(plaintext.utf8), using: key, nonce: nonce) else {
      throw SealError("sealing failed")
    }
    return toBase64([sealVersion] + iv + [UInt8](box.ciphertext) + [UInt8](box.tag))
  }

  /// open a value made by ``seal(_:_:iv:)``; throws ``SealError`` for a wrong secret or damaged
  /// value.
  public static func unseal(_ secret: [UInt8], _ sealed: String) throws(SealError) -> String {
    guard let bytes = try? fromBase64(sealed) else {
      throw SealError("the sealed value is not base64")
    }
    guard bytes.count >= 1 + sealIvLength + sealTagLength else {
      throw SealError("the sealed value is too short")
    }
    guard bytes[0] == sealVersion else { throw SealError("unknown seal version \(bytes[0])") }
    let key = try sealKey(secret)
    let tagStart = bytes.count - sealTagLength
    guard let nonce = try? AES.GCM.Nonce(data: bytes[1..<1 + sealIvLength]),
      let box = try? AES.GCM.SealedBox(
        nonce: nonce, ciphertext: bytes[(1 + sealIvLength)..<tagStart], tag: bytes[tagStart...]),
      let plaintext = try? AES.GCM.open(box, using: key)
    else { throw SealError("wrong secret, or the sealed value is damaged") }
    guard let text = String(bytes: plaintext, encoding: .utf8) else {
      throw SealError("the sealed value is not text")
    }
    return text
  }
}
