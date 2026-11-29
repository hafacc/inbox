import Foundation

/// what another app asks a new message to start with: a `mailto:` link's fields, or a share's.
public struct ComposePrefill: Sendable, Hashable {
  /// `To` recipients.
  public var to: [Mailbox]
  /// `Cc` recipients.
  public var cc: [Mailbox]
  /// `Bcc` recipients.
  public var bcc: [Mailbox]
  /// subject, on one line.
  public var subject: String
  /// body text, Markdown.
  public var body: String

  /// make a prefill; every field defaults to empty.
  public init(
    to: [Mailbox] = [], cc: [Mailbox] = [], bcc: [Mailbox] = [], subject: String = "",
    body: String = ""
  ) {
    self.to = to
    self.cc = cc
    self.bcc = bcc
    self.subject = subject
    self.body = body
  }
}

/// mail links and shares from other apps as a new message's start
/// (`shared/src/compose/prefill.ts`).
public enum Prefill {
  /// the deliverable addresses in `lists` (each an address header value), once each, in order.
  public static func addresses(_ lists: [String]) -> [Mailbox] {
    onceEach(
      lists.flatMap { list in Mime.parseAddressList(list) }.filter { person in
        PlainAddress.isPlainAddress(person.email) && ComposeAddress.isEmailAddress(person.email)
      })
  }

  /// a `mailto:` URI (RFC 6068) as a new message's start, or nil when `uri` isn't one: the
  /// addresses before `?` and in `to=` go to To, `cc=` and `bcc=` to Cc and Bcc, `subject=` and
  /// `body=` fill those; undeliverable addresses are dropped and the subject kept to one line.
  public static func mailto(_ uri: String) -> ComposePrefill? {
    let trimmed = JavaScriptText.trim(uri)
    guard trimmed.prefix(7).lowercased() == "mailto:" else { return nil }
    let rest = trimmed.dropFirst(7)
    let query = rest.firstIndex(of: "?")
    var to = [PercentDecoding.lossy(String(rest[..<(query ?? rest.endIndex)]))]
    var cc: [String] = []
    var bcc: [String] = []
    var subject = ""
    var body = ""
    let pairs =
      query.map {
        rest[rest.index(after: $0)...].split(separator: "&", omittingEmptySubsequences: false)
      }
      ?? []
    for pair in pairs {
      guard let equals = pair.firstIndex(of: "=") else { continue }
      let value = PercentDecoding.lossy(String(pair[pair.index(after: equals)...]))
      switch pair[..<equals].lowercased() {
      case "to": to.append(value)
      case "cc": cc.append(value)
      case "bcc": bcc.append(value)
      case "subject": subject = value
      case "body": body = value
      default: break
      }
    }
    return ComposePrefill(
      to: addresses(to), cc: addresses(cc), bcc: addresses(bcc), subject: oneLine(subject),
      body: body)
  }

  /// a share's fields added to a `mailto:` link's (`link`, when the share had one): addresses
  /// joined once each, the share's subject over the link's, and the two bodies one after the other.
  public static func merge(_ link: ComposePrefill?, _ share: ComposePrefill) -> ComposePrefill {
    let base = link ?? ComposePrefill()
    let subject = oneLine(share.subject)
    return ComposePrefill(
      to: onceEach(base.to + share.to), cc: onceEach(base.cc + share.cc),
      bcc: onceEach(base.bcc + share.bcc), subject: subject.isEmpty ? base.subject : subject,
      body: [base.body, share.body].filter { !JavaScriptText.trim($0).isEmpty }.joined(
        separator: "\n\n"))
  }

  private static func onceEach(_ people: [Mailbox]) -> [Mailbox] {
    var seen: Set<String> = []
    return people.filter { person in seen.insert(PlainAddress.addressKey(person.email)).inserted }
  }

  private static func oneLine(_ text: String) -> String {
    JavaScriptText.trim(
      text.replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression))
  }
}
