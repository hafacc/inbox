import Foundation

/// which account a push is for, as Android core's `notify/Push.kt`.
public enum Push {
  /// whether a push naming `account` is for the account signed in here (`signedInEmail`, nil
  /// when signed out): pushes for another account (one signed out of, or a token the server
  /// hasn't dropped yet) aren't shown.
  public static func isForAccount(_ account: String, signedInEmail: String?) -> Bool {
    if let signedInEmail {
      let named = account.trimmingCharacters(in: .whitespacesAndNewlines)
      return !named.isEmpty
        && named.caseInsensitiveCompare(
          signedInEmail.trimmingCharacters(in: .whitespacesAndNewlines))
          == .orderedSame
    } else {
      return false
    }
  }
}
