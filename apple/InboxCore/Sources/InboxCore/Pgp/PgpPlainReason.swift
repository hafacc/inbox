import Foundation

/// why mail from @hafa.cc went as is though a recipient had a key.
///
/// kept on the message itself in ``Pgp/plainReasonHeader``; a port of
/// shared/src/pgp/plain-reason.ts.
public enum PlainReason: String, Sendable, Hashable, Codable, CaseIterable {
  /// the account had no key.
  case noOwnKey = "no-own-key"
  /// someone had no key.
  case missingKeys = "missing-keys"
  /// the sender chose to send without encryption.
  case chosen = "chosen"
}

extension Pgp {
  /// the header a message from @hafa.cc carries when it went as is though a recipient had a key.
  ///
  /// its thread reads it to say so later; its value is a ``PlainReason``'s raw value.
  public static let plainReasonHeader = "X-Inbox-Unencrypted"

  /// the reason in an `X-Inbox-Unencrypted` value (trimmed, any case), or nil when it names none.
  public static func plainReasonOf(_ value: String) -> PlainReason? {
    PlainReason(rawValue: value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
  }
}
