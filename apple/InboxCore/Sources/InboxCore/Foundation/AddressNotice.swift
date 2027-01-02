import Foundation

/// `users/{uid}.addressSetup` as the address notice reads it.
public struct SetupState: Sendable, Hashable, Codable {
  /// `pending`, `verifying`, `active` or `releasing`.
  public let status: String
  /// `error.code`, or nil.
  public let errorCode: String?
  /// when the server last changed it, epoch milliseconds, or nil.
  public let updatedAt: Int64?

  /// make a setup state from its fields.
  public init(status: String, errorCode: String?, updatedAt: Int64?) {
    self.status = status
    self.errorCode = errorCode
    self.updatedAt = updatedAt
  }
}

/// why the @hafa.cc address needs the user.
public enum AddressTrouble: String, Sendable, Hashable, Codable {
  /// setup reported a problem.
  case error
  /// setup has sat unfinished too long.
  case stalled
}

/// what the inbox's address notice shows.
public enum AddressNoticeState: String, Sendable, Hashable, Codable {
  /// setup is under way and fine: a calm line, no dots.
  case working
  /// setup needs the user: the reason, "Fix it" and the dots.
  case error
}

/// when the @hafa.cc address setup needs pointing out (`shared/src/address-notice.ts`).
public enum AddressNotice {
  /// how long setup may sit unfinished before the app points it out, in milliseconds.
  public static let setupStallMs: Int64 = 30 * 60 * 1000

  /// why the @hafa.cc address needs the user.
  ///
  /// setup reported a problem (`error`), or it has sat pending or verifying for over half an hour
  /// (`stalled`); nil when nothing is wrong. The server retries Cloudflare by itself, so its
  /// `cloudflare` code counts only once setup has stalled.
  public static func addressTrouble(_ setup: SetupState?, now: Int64) -> AddressTrouble? {
    guard let setup else { return nil }
    let unfinished = setup.status == "pending" || setup.status == "verifying"
    if let code = setup.errorCode, code != "cloudflare" {
      return .error
    } else if unfinished, let updatedAt = setup.updatedAt, now - updatedAt > setupStallMs {
      return .stalled
    } else {
      return nil
    }
  }

  /// what the inbox's address notice shows: `working` while setup is under way and fine,
  /// `error` once ``addressTrouble(_:now:)`` finds a problem, or nil when there is no setup or it
  /// finished.
  public static func addressNoticeState(_ setup: SetupState?, now: Int64) -> AddressNoticeState? {
    guard let setup else { return nil }
    if addressTrouble(setup, now: now) != nil {
      return .error
    } else {
      return setup.status == "pending" || setup.status == "verifying" ? .working : nil
    }
  }

  /// what the inbox's notice says after "Your @hafa.cc address isn't set up.": the reason setup
  /// gave (``errorText(_:)``), "Setup has stalled.", or nil while nothing is wrong (Android
  /// core's `addressNoticeText`).
  public static func noticeText(_ setup: SetupState?, now: Int64) -> String? {
    switch addressTrouble(setup, now: now) {
    case .error: errorText(setup?.errorCode) ?? "Setup stopped."
    case .stalled: "Setup has stalled."
    case nil: nil
    }
  }

  /// what a setup error code means to the user; nil for none (Android core's
  /// `addressErrorText`).
  public static func errorText(_ code: String?) -> String? {
    switch code {
    case nil: nil
    case "confirm-by-hand": "Open the link in the email from Cloudflare to finish. Check Spam too."
    case "not-configured": "@hafa.cc addresses aren't available yet."
    default: "Still setting up; this can take a few minutes."
    }
  }

  /// what the address screen says under the address for its setup's `status` (Android core's
  /// `addressStatusText`); empty for none.
  public static func statusText(_ status: String?, address: String) -> String {
    switch status {
    case "pending": "Setting up…"
    case "verifying": "Confirming your Gmail address…"
    case "active": "Mail to \(address) arrives here."
    case "releasing": "Releasing…"
    default: ""
    }
  }
}
