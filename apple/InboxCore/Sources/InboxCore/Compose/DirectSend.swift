import Foundation

/// one address Gmail can send as, as `settings.sendAs.list` gives it.
public struct SendAsAddress: Sendable, Hashable, Codable {
  /// the address.
  public let sendAsEmail: String
  /// whether it is the account's own Gmail address.
  public let isPrimary: Bool?
  /// gmail's verification of an alias.
  public let verificationStatus: String?

  /// make a send-as address.
  public init(sendAsEmail: String, isPrimary: Bool? = nil, verificationStatus: String? = nil) {
    self.sendAsEmail = sendAsEmail
    self.isPrimary = isPrimary
    self.verificationStatus = verificationStatus
  }
}

/// an outbox doc as the direct-send decision reads it.
public struct DirectSendDoc: Sendable, Hashable, Codable {
  /// its status.
  public let status: String
  /// its send time, epoch milliseconds.
  public let sendAt: Int64
  /// the names of every field it has.
  public let fields: [String]

  /// make a doc.
  public init(status: String, sendAt: Int64, fields: [String]) {
    self.status = status
    self.sendAt = sendAt
    self.fields = fields
  }
}

/// what a device knows when a send now's undo window ends.
public struct DirectSendInput: Sendable, Hashable, Codable {
  /// whether this device pressed Send (not a scheduled time) and the send wasn't undone.
  public let sendNow: Bool
  /// the outbox docs of the send: 1, or more for an encrypted send with Bcc copies.
  public let docs: Int
  /// whether the device is online.
  public let online: Bool
  /// whether its From sends through Gmail (``DirectSend/isGmailRoute(_:sendAs:resendDomain:)``).
  public let gmailRoute: Bool
  /// the `sendAt` this device wrote.
  public let wroteSendAt: Int64
  /// the doc as read now, or nil when it is gone.
  public let doc: DirectSendDoc?
  /// the device clock, epoch milliseconds.
  public let now: Int64

  /// make an input.
  public init(
    sendNow: Bool, docs: Int, online: Bool, gmailRoute: Bool, wroteSendAt: Int64,
    doc: DirectSendDoc?, now: Int64
  ) {
    self.sendNow = sendNow
    self.docs = docs
    self.online = online
    self.gmailRoute = gmailRoute
    self.wroteSendAt = wroteSendAt
    self.doc = doc
    self.now = now
  }
}

/// whether the device sends it (`send`), or why the server's task does.
public enum DirectSendDecision: String, Sendable, Hashable, Codable {
  /// the device sends it.
  case send
  /// a scheduled send, or one undone or written elsewhere.
  case scheduled
  /// an encrypted send with Bcc copies.
  case copies
  /// no connection.
  case offline
  /// from @hafa.cc, or an address Gmail hasn't verified.
  case notGmail = "not-gmail"
  /// the doc is gone (undone).
  case noDoc = "no-doc"
  /// no longer `waiting`: the server, or another device, has it.
  case taken
  /// rescheduled since.
  case moved
  /// it carries an attempt record of the server's (a send again after an attempt).
  case serverRecord = "server-record"
  /// its time hasn't come by this device's clock.
  case early
  /// past ``DirectSend/directSendLateMs``: the server's task is on it.
  case late
}

/// a `name: value` header line.
public struct HeaderLine: Sendable, Hashable, Codable {
  /// the header's name.
  public let name: String
  /// its value.
  public let value: String

  /// make a header line.
  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

/// a Gmail error as the device saw it: its HTTP status and Google's reason.
public struct GmailFailure: Sendable, Hashable, Codable {
  /// the HTTP status.
  public let status: Int
  /// google's reason, or nil.
  public let reason: String?

  /// make a failure.
  public init(status: Int, reason: String?) {
    self.status = status
    self.reason = reason
  }
}

/// what a device does after its own `drafts.send` failed.
public enum DirectSendFailure: String, Sendable, Hashable, Codable {
  /// a refusal retrying can't fix, recorded as `failed` with `rejected`.
  case rejected
  /// anything else: the doc stays `sending` for the server's takeover.
  case leave
}

/// a send now that is still on screen and online when its undo window ends goes from the device
/// (`drafts.send`) instead of waiting for the server's Cloud Task; the server stays the backup
/// (`shared/src/direct-send.ts`).
public enum DirectSend {
  /// the fields clients write on an outbox doc; any other field is the server's attempt record.
  public static let clientOutboxFields = [
    "draftId", "from", "status", "sendAt", "chosenAt", "threadId",
  ]

  /// how long past its `sendAt` a device still sends a send now itself; later, the server has it.
  ///
  /// The rules refuse a claim more than 60 s past `sendAt` by the server's clock, which leaves room
  /// for a device clock up to 30 s behind.
  public static let directSendLateMs: Int64 = 30_000

  /// longest a device lets pass between starting its claim and handing the draft to Gmail; past
  /// it, the claim stays as it is and the server's takeover settles the send once the lease ends.
  public static let directHandoverMaxMs: Int64 = 60_000

  /// longest a device counts on Gmail's answer to its `drafts.send`; past it, the server's
  /// takeover settles the send once the lease ends, unless the answer still comes first: the
  /// device records it under its claim (never sending again), which the rules accept only while
  /// that claim stands.
  public static let directSendTimeoutMs: Int64 = 30_000

  /// whether `from` sends through Gmail, by the server's own check: not on `resendDomain`, and the
  /// Gmail address or a send-as alias Gmail has verified.
  public static func isGmailRoute(_ from: String, sendAs: [SendAsAddress], resendDomain: String)
    -> Bool
  {
    let address = PlainAddress.addressKey(from)
    let pieces = address.split(separator: "@", omittingEmptySubsequences: false)
    if pieces.count > 1 && String(pieces[1]) == resendDomain {
      return false
    } else {
      return sendAs.contains { alias in
        alias.sendAsEmail.lowercased() == address
          && (alias.isPrimary == true || alias.verificationStatus == "accepted")
      }
    }
  }

  /// whether this device sends a send now itself when its undo window ends.
  ///
  /// one doc, online, from a Gmail address, still `waiting` at the time this device wrote, with
  /// only the fields clients write, and no more than ``directSendLateMs`` late. Checked on the doc
  /// as last seen, and again on the doc as read in the claim's transaction.
  public static func directSendDecision(_ input: DirectSendInput) -> DirectSendDecision {
    if !input.sendNow {
      return .scheduled
    } else if input.docs != 1 {
      return .copies
    } else if !input.online {
      return .offline
    } else if !input.gmailRoute {
      return .notGmail
    } else if let doc = input.doc {
      if doc.status != "waiting" {
        return .taken
      } else if doc.sendAt != input.wroteSendAt {
        return .moved
      } else if !doc.fields.allSatisfy({ field in clientOutboxFields.contains(field) }) {
        return .serverRecord
      } else if input.now < doc.sendAt {
        return .early
      } else if input.now > doc.sendAt + directSendLateMs {
        return .late
      } else {
        return .send
      }
    } else {
      return .noDoc
    }
  }

  // a display name of plain words or quoted strings, then one address in angle brackets.
  private static let namedMailbox = ComposePattern(
    "^(?:\"(?:[^\"\\\\\\r\\n]|\\\\[^\\n\\r\\x{2028}\\x{2029}])*\"|[^\"<>@,;:()\\r\\n])*"
      + "<([^<>\(ComposePattern.space)@]+@[^<>\(ComposePattern.space)@]+)>\\z")
  private static let bareMailbox = ComposePattern(
    "^[^\"<>@,;:()\(ComposePattern.space)]+@[^\"<>@,;:()\(ComposePattern.space)]+\\z")

  /// the draft's sender, lower-cased, when its headers hold exactly one `From` naming one plain
  /// mailbox; nil for anything else (two headers, a group, two mailboxes, comments), which the
  /// device leaves to the server's full parse.
  public static func draftSender(_ headers: [HeaderLine]) -> String? {
    let fields = headers.filter { header in header.name.lowercased() == "from" }
    guard fields.count == 1, let field = fields.first else { return nil }
    let value = JavaScriptText.trim(field.value)
    if let named = namedMailbox.firstMatch(value)?.group(1) {
      return named.lowercased()
    } else if bareMailbox.test(value) {
      return value.lowercased()
    } else {
      return nil
    }
  }

  private static let rateReasons: Set<String> = [
    "rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded", "dailyLimitExceeded",
  ]

  /// what a device does after its own `drafts.send` failed (`error` nil when no answer came),
  /// reading the error as the server does.
  ///
  /// `rejected` for a refusal retrying can't fix (recorded as `failed` with `rejected`, as the
  /// server records it), `leave` for anything else: no answer, a limit, a server error, an expired
  /// token or a draft gone (whose send the server looks up). The doc then stays `sending`, and the
  /// server's takeover settles it once the lease ends. The device never retries.
  public static func directSendFailure(_ error: GmailFailure?) -> DirectSendFailure {
    if let error {
      let status = error.status
      let passing =
        status == 401 || status == 404 || status == 408 || status == 429 || status >= 500
        || (status == 403 && rateReasons.contains(error.reason ?? ""))
      return status >= 400 && !passing ? .rejected : .leave
    } else {
      return .leave
    }
  }
}
