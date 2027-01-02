import Foundation
import Security

/// where this device keeps the unlocked private key between launches.
protocol KeyVault: Sendable {
  /// the armored private key kept here, or nil when none is; throws when it can't be read now,
  /// as before the first unlock after a restart.
  func load() throws -> String?
  /// keep an armored private key, replacing any kept before.
  func store(_ armoredKey: String) throws
  /// forget the kept key.
  func delete()
}

/// a Keychain error, by its `OSStatus`.
struct KeychainError: Error {
  /// the status Keychain returned.
  var status: OSStatus
}

/// the unlocked private key in the iOS Keychain for one account: a generic password readable
/// after the first unlock (so mail opens in the background too), on this device only, never
/// synced or restored to another device.
struct KeychainVault: KeyVault {
  /// the account it holds the key of, the Firebase uid.
  var account: String
  /// the Keychain service it is kept under.
  var service = Self.pgpService

  private static let pgpService = "cc.hafa.inbox.pgp"

  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: false,
    ]
  }

  func load() throws -> String? {
    var request = query
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &item)
    guard status != errSecItemNotFound else { return nil }
    guard status == errSecSuccess, let data = item as? Data else {
      throw KeychainError(status: status)
    }
    return String(data: data, encoding: .utf8)
  }

  func store(_ armoredKey: String) throws {
    delete()
    var item = query
    item[kSecValueData as String] = Data(armoredKey.utf8)
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else { throw KeychainError(status: status) }
  }

  func delete() {
    SecItemDelete(query as CFDictionary)
  }

  /// forget every account's key on this device, as signing out does.
  static func deleteAll() {
    deleteAll(service: pgpService)
  }

  /// forget what every account but `account` (every account when nil) keeps under `service`.
  static func deleteAll(service: String, except account: String? = nil) {
    let all: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
    ]
    guard let account else {
      SecItemDelete(all as CFDictionary)
      return
    }
    var request = all
    request[kSecMatchLimit as String] = kSecMatchLimitAll
    request[kSecReturnAttributes as String] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess,
      let items = found as? [[String: Any]]
    else { return }
    for item in items {
      if let other = item[kSecAttrAccount as String] as? String, other != account {
        KeychainVault(account: other, service: service).delete()
      }
    }
  }
}

/// a key kept in memory only, for the demo.
final class MemoryVault: KeyVault, @unchecked Sendable {
  private let lock = NSLock()
  private var key: String?

  /// a vault holding `key` to begin with.
  init(key: String? = nil) {
    self.key = key
  }

  func load() -> String? {
    lock.withLock { key }
  }

  func store(_ armoredKey: String) throws {
    lock.withLock { key = armoredKey }
  }

  func delete() {
    lock.withLock { key = nil }
  }
}
