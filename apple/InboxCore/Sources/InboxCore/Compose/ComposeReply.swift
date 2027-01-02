import Foundation

/// the headers of the message being replied to that threading needs.
public struct ReplySource: Sendable, Hashable, Codable {
  /// its `Message-ID`, angle brackets included.
  public let messageId: String
  /// its `References` header, or nil.
  public let references: String?
  /// its `In-Reply-To` header, or nil.
  public let inReplyTo: String?
  /// its decoded `Subject`.
  public let subject: String

  /// make a reply source.
  public init(messageId: String, references: String?, inReplyTo: String?, subject: String) {
    self.messageId = messageId
    self.references = references
    self.inReplyTo = inReplyTo
    self.subject = subject
  }
}

/// threading headers for a reply.
public struct ReplyHeaders: Sendable, Hashable, Codable {
  /// the reply's subject.
  public let subject: String
  /// `In-Reply-To`: the replied-to message's id.
  public let inReplyTo: String
  /// `References`: message ids, oldest first.
  public let references: [String]

  /// make reply headers.
  public init(subject: String, inReplyTo: String, references: [String]) {
    self.subject = subject
    self.inReplyTo = inReplyTo
    self.references = references
  }
}

/// the people on the message being replied to.
public struct ReplyParticipants: Sendable, Hashable, Codable {
  /// `From`.
  public let from: [Mailbox]
  /// `Reply-To`; empty when the header is absent.
  public let replyTo: [Mailbox]
  /// `To`.
  public let to: [Mailbox]
  /// `Cc`.
  public let cc: [Mailbox]

  /// make participants.
  public init(from: [Mailbox], replyTo: [Mailbox], to: [Mailbox], cc: [Mailbox]) {
    self.from = from
    self.replyTo = replyTo
    self.to = to
    self.cc = cc
  }
}

/// recipients of a reply.
public struct ReplyRecipients: Sendable, Hashable, Codable {
  /// `To`.
  public let to: [Mailbox]
  /// `Cc`.
  public let cc: [Mailbox]

  /// make recipients.
  public init(to: [Mailbox], cc: [Mailbox]) {
    self.to = to
    self.cc = cc
  }
}

/// subject and threading headers of a reply or forward; no threading when the source has no
/// `<id>`.
public struct AnswerHeaders: Sendable, Hashable, Codable {
  /// the answer's subject.
  public let subject: String
  /// `In-Reply-To`, or nil when the source's `Message-ID` holds no `<id>`.
  public let inReplyTo: String?
  /// `References`, oldest first; empty when the source's `Message-ID` holds no `<id>`.
  public let references: [String]

  /// make answer headers.
  public init(subject: String, inReplyTo: String?, references: [String]) {
    self.subject = subject
    self.inReplyTo = inReplyTo
    self.references = references
  }
}

/// reply and forward subjects, threading headers and recipients
/// (`shared/src/compose/reply.ts`).
public enum ComposeReply {
  private static let replyPrefix = ComposePattern(
    "^re(\\[[0-9]+\\])?[\(ComposePattern.space)]*:", ignoreCase: true)
  private static let forwardPrefix = ComposePattern(
    "^(fwd?|fw)[\(ComposePattern.space)]*:", ignoreCase: true)
  // control characters aren't taken inside an id: buildMime refuses them in a header.
  private static let messageId = ComposePattern("<[^<>\(ComposePattern.space)\\p{Cc}]+>")

  /// a reply's subject: kept when it already starts with `Re:` (any case, `Re[2]:` too), else
  /// `Re: ` in front.
  public static func replySubject(_ subject: String) -> String {
    let trimmed = JavaScriptText.trim(subject)
    if replyPrefix.test(trimmed) {
      return trimmed
    } else {
      return trimmed.isEmpty ? "Re:" : "Re: \(trimmed)"
    }
  }

  /// a forward's subject: kept when it already starts with `Fwd:` or `Fw:`, else `Fwd: ` in
  /// front.
  public static func forwardSubject(_ subject: String) -> String {
    let trimmed = JavaScriptText.trim(subject)
    if forwardPrefix.test(trimmed) {
      return trimmed
    } else {
      return trimmed.isEmpty ? "Fwd:" : "Fwd: \(trimmed)"
    }
  }

  /// the `<…>` message ids in a header value, in order.
  public static func messageIds(_ header: String?) -> [String] {
    if let header {
      return messageId.matches(header).map(\.text)
    } else {
      return []
    }
  }

  /// threading headers for replying to `source` (RFC 5322 §3.6.4).
  ///
  /// `In-Reply-To` is its id; `References` is its `References` (or, without one, its single
  /// `In-Reply-To` id) followed by its id, each id once, however long the chain. Nil when its
  /// `messageId` holds no `<id>`.
  public static func replyHeaders(_ source: ReplySource) -> ReplyHeaders? {
    guard let own = messageIds(source.messageId).first else { return nil }
    var earlier = messageIds(source.references)
    if earlier.isEmpty {
      let replied = messageIds(source.inReplyTo)
      if replied.count == 1 { earlier = replied }
    }
    var seen: Set<String> = [own]
    var references: [String] = []
    for id in earlier where !seen.contains(id) {
      seen.insert(id)
      references.append(id)
    }
    references.append(own)
    return ReplyHeaders(
      subject: replySubject(source.subject), inReplyTo: own, references: references)
  }

  /// what keeps an answer to `source` in its thread.
  ///
  /// a reply's subject (``replySubject(_:)``), or with `forward` a forward's
  /// (``forwardSubject(_:)``), and for both ``replyHeaders(_:)``' `In-Reply-To` and `References`.
  /// Gmail files a message sent with a thread id into that thread only when these hold and the
  /// subjects match. A source whose `messageId` holds no `<id>` gives no threading headers, so
  /// nothing of it is copied into the answer's header.
  public static func answerHeaders(_ source: ReplySource, forward: Bool) -> AnswerHeaders {
    let subject = forward ? forwardSubject(source.subject) : replySubject(source.subject)
    if let threading = replyHeaders(source) {
      return AnswerHeaders(
        subject: subject, inReplyTo: threading.inReplyTo, references: threading.references)
    } else {
      return AnswerHeaders(subject: subject, inReplyTo: nil, references: [])
    }
  }

  private static func withoutAddresses(_ mailboxes: [Mailbox], _ excluded: inout Set<String>)
    -> [Mailbox]
  {
    var out: [Mailbox] = []
    for mailbox in mailboxes {
      let key = PlainAddress.addressKey(mailbox.email)
      if excluded.contains(key) { continue }
      excluded.insert(key)
      out.append(mailbox)
    }
    return out
  }

  /// who a reply goes to.
  ///
  /// To someone else's message: `Reply-To` if present, else `From`. To one of the user's own
  /// messages (its `From` is one of `ownAddresses`): the original `To`, or the sender again when
  /// that leaves no one. Reply all adds the original `To` and `Cc` as `Cc`. The user's own
  /// addresses and repeats (compared case-insensitively) are dropped.
  public static func replyRecipients(
    _ original: ReplyParticipants, ownAddresses: [String], replyAll: Bool
  ) -> ReplyRecipients {
    let own = Set(ownAddresses.map(PlainAddress.addressKey))
    let fromMe = original.from.contains { mailbox in
      own.contains(PlainAddress.addressKey(mailbox.email))
    }
    var used = own
    var to: [Mailbox]
    if fromMe {
      to = withoutAddresses(original.to, &used)
      if to.isEmpty { to = original.from }
    } else {
      to = withoutAddresses(original.replyTo.isEmpty ? original.from : original.replyTo, &used)
    }
    for mailbox in to { used.insert(PlainAddress.addressKey(mailbox.email)) }
    let cc =
      replyAll ? withoutAddresses(fromMe ? original.cc : original.to + original.cc, &used) : []
    return ReplyRecipients(to: to, cc: cc)
  }

  /// who a reply to `message` weighs, from its `From` (the first address), `Reply-To`, `To` and
  /// `Cc` headers.
  public static func replyParticipants(_ message: GmailMessage) -> ReplyParticipants {
    let payload = message.payload
    return ReplyParticipants(
      from: Array(Mime.parseAddressList(payload?.header("From")).prefix(1)),
      replyTo: Mime.parseAddressList(payload?.header("Reply-To")),
      to: Mime.parseAddressList(payload?.header("To")),
      cc: Mime.parseAddressList(payload?.header("Cc")))
  }

  /// whether answering `original` offers Reply all: it would reach more than one other person.
  public static func offersReplyAll(_ original: ReplyParticipants, ownAddresses: [String])
    -> Bool
  {
    let recipients = replyRecipients(original, ownAddresses: ownAddresses, replyAll: true)
    return recipients.to.count + recipients.cc.count > 1
  }

  /// the user's address the original was sent to (first in `To`, then `Cc`), to reply from; else
  /// `fallback`.
  public static func replyFromAddress(
    _ original: ReplyParticipants, ownAddresses: [String], fallback: String
  ) -> String {
    var own: [String: String] = [:]
    for address in ownAddresses { own[PlainAddress.addressKey(address)] = address }
    for mailbox in original.to + original.cc {
      if let match = own[PlainAddress.addressKey(mailbox.email)] { return match }
    }
    return fallback
  }
}
