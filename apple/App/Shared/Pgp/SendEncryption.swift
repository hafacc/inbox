import Foundation
import InboxCore

/// the mark on Send and on recipients with a key, as web's `encryptionMark`.
enum EncryptionMark: Sendable, Hashable {
  /// the message goes encrypted.
  case lock
  /// it goes as is though someone has a key.
  case warning

  /// its SF Symbol.
  var symbol: String {
    switch self {
    case .lock: "lock"
    case .warning: "exclamationmark.triangle"
    }
  }
}

/// what Send does about encryption by the keys known so far, as web's `SendEncryption`.
enum SendEncryption: Sendable, Hashable {
  /// from @hafa.cc, every recipient has a key, and this device holds the account's.
  case encrypted
  /// some recipients (lower-cased, in order) have no key; `warn` when others have one.
  case missing([String], warn: Bool)
  /// everyone has a key, but this device hasn't unlocked the account's.
  case locked
  /// still looking up keys.
  case pending
  /// everyone has a key, but the account has none of its own yet.
  case noOwnKey
  /// not from @hafa.cc, or no recipients yet.
  case plain

  /// what Send does for a message from `from` to `recipients` (lower-cased), given the keys
  /// looked up so far, whether the account has a key and whether this device unlocked it.
  static func of(
    from: String, recipients: [String], known: [String: String?], accountHasKey: Bool,
    unlocked: Bool
  ) -> SendEncryption {
    var unique: [String] = []
    for recipient in recipients.map(PlainAddress.addressKey) where !unique.contains(recipient) {
      unique.append(recipient)
    }
    guard (try? Pgp.splitAddress(from).domain) == Pgp.encryptingDomain, !unique.isEmpty else {
      return .plain
    }
    // absent from `known` is still being looked up; present but empty is none found.
    let missing = unique.filter { known[$0].map(\.isNilOrEmpty) ?? false }
    let keyed = unique.filter { !(known[$0] ?? nil).isNilOrEmpty }.count
    if !missing.isEmpty {
      return .missing(missing, warn: keyed > 0)
    } else if keyed < unique.count {
      return .pending
    } else if !accountHasKey {
      return .noOwnKey
    } else {
      return unlocked ? .encrypted : .locked
    }
  }

  /// the mark: a lock when it goes encrypted (a locked device asks to unlock first), a warning
  /// when it goes as is though someone has a key, else none; `unencrypted`: the user chose to
  /// send without encryption.
  func mark(unencrypted: Bool) -> EncryptionMark? {
    switch self {
    case .encrypted: .lock
    case .locked: unencrypted ? .warning : .lock
    case .missing(_, let warn): warn ? .warning : nil
    case .noOwnKey: .warning
    case .pending, .plain: nil
    }
  }

  /// why a message with a warning mark goes as is.
  func plainReason(unencrypted: Bool) -> PlainReason? {
    switch self {
    case .locked: unencrypted ? .chosen : nil
    case .missing(_, let warn): warn ? .missingKeys : nil
    case .noOwnKey: .noOwnKey
    case .encrypted, .pending, .plain: nil
    }
  }
}

extension PlainReason {
  /// the short reason a message in the composer goes as is.
  var composerText: String {
    switch self {
    case .noOwnKey: "Not encrypted — encryption isn't set up"
    case .missingKeys: "Not encrypted — not everyone has a key"
    case .chosen: "Not encrypted — you chose to send without encryption"
    }
  }

  /// the short reason a sent message went as is, for its note in the thread.
  var sentText: String {
    switch self {
    case .noOwnKey: "Sent unencrypted — encryption wasn't set up"
    case .missingKeys: "Sent unencrypted — not everyone had a key"
    case .chosen: "Sent unencrypted — you chose to"
    }
  }
}

extension Optional where Wrapped == String {
  fileprivate var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}
