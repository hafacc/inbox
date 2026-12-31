import Foundation
import InboxCore

/// one passkey's sealed copy of the private key (`users/{uid}.pgp.sealed[]`).
struct SealedCopy: Hashable, Sendable, Identifiable {
  /// the passkey's credential id, base64url.
  var credentialId: String
  /// its PRF salt, base64url.
  var salt: String
  /// the private key sealed with the passkey's PRF output.
  var sealedPrivateKey: String
  /// label shown in Settings.
  var name: String
  /// when it was added, epoch milliseconds.
  var addedAt: Int64

  var id: String { credentialId }
}

/// `users/{uid}.pgp`: the public key and the private key's sealed copies
/// (docs/pgp-contract.md), written whole.
struct PgpRecord: Hashable, Sendable {
  /// armored public key.
  var publicKey: String
  /// one per passkey, at most ``maxPasskeys``.
  var sealed: [SealedCopy]
  /// the copy the recovery phrase opens.
  var recoverySealed: RecoverySealed

  /// most passkeys the rules allow.
  static let maxPasskeys = 8
  /// longest passkey label the rules allow.
  static let maxName = 100

  /// the `pgp` field as read (timestamps as epoch milliseconds); nil when absent or not well
  /// formed.
  init?(_ value: JSONValue?) {
    guard let value, let publicKey = value["publicKey"]?.stringValue,
      let recovery = value["recoverySealed"], let kdf = recovery["kdf"],
      let salt = recovery["salt"]?.stringValue,
      let sealedKey = recovery["sealedPrivateKey"]?.stringValue,
      let kdfName = kdf["name"]?.stringValue, let memory = kdf["memoryKiB"]?.intValue,
      let iterations = kdf["iterations"]?.intValue, let parallelism = kdf["parallelism"]?.intValue
    else { return nil }
    self.publicKey = publicKey
    sealed = (value["sealed"]?.arrayValue ?? []).compactMap { entry in
      guard let credentialId = entry["credentialId"]?.stringValue,
        let salt = entry["salt"]?.stringValue,
        let sealedPrivateKey = entry["sealedPrivateKey"]?.stringValue
      else { return nil }
      return SealedCopy(
        credentialId: credentialId, salt: salt, sealedPrivateKey: sealedPrivateKey,
        name: entry["name"]?.stringValue ?? "", addedAt: entry["addedAt"]?.int64Value ?? 0)
    }
    recoverySealed = RecoverySealed(
      salt: salt, sealedPrivateKey: sealedKey,
      kdf: RecoveryKdf(
        name: kdfName, memoryKiB: memory, iterations: iterations, parallelism: parallelism))
  }

  /// a record from its parts.
  init(publicKey: String, sealed: [SealedCopy], recoverySealed: RecoverySealed) {
    self.publicKey = publicKey
    self.sealed = sealed
    self.recoverySealed = recoverySealed
  }
}
