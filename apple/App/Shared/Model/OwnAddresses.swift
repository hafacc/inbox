/// the account's own addresses, kept in the Keychain group the app and its notification extension
/// share, so the extension tells Reply from Reply all as the app does.
enum OwnAddresses {
  private static let service = "cc.hafa.inbox.addresses"

  /// keep `addresses` for account `uid`.
  static func save(_ addresses: [String], uid: String) {
    let vault = KeychainVault(account: uid, service: service)
    let joined = addresses.joined(separator: "\n")
    if (try? vault.load()) != joined { try? vault.store(joined) }
  }

  /// the addresses kept for account `uid`; empty when none are.
  static func load(uid: String) -> [String] {
    let kept = try? KeychainVault(account: uid, service: service).load()
    return kept?.split(separator: "\n").map(String.init) ?? []
  }

  /// forget the addresses kept for account `uid`.
  static func delete(uid: String) {
    KeychainVault(account: uid, service: service).delete()
  }

  /// forget the addresses kept for every account.
  static func deleteAll() {
    KeychainVault.deleteAll(service: service)
  }
}
