import Foundation

/// a reopened draft's plain text, split back into what was typed, its signature and the quote
/// this app put below it.
public struct DraftText: Sendable, Hashable {
  /// what kind of message the draft is.
  public let mode: DraftMode
  /// the typed Markdown, without the signature or the quote.
  public let markdown: String
  /// the signature after the last `-- ` line, nil for none.
  public let signature: String?
  /// a reply's quote as text, attribution line first; nil for none.
  public let quoteText: String?
}

/// what kind of message a draft is, read from its headers.
public enum DraftMode: String, Sendable, Hashable {
  /// a new message.
  case new
  /// a reply.
  case reply
  /// a forward: its original is part of what was typed, not a quote below it.
  case forward
}

/// reading a saved draft back into the composer, ported from the web composer's
/// (`web/src/lib/compose/compose-model.ts`: `draftSnapshot`, `splitDraftText`,
/// `markdownFromText`, `quoteFromText`), which Android's guess agrees with but for a draft that
/// is all quote.
public enum DraftReading {
  private static let forwardPrefix = ComposePattern(
    "^(fwd?|fw)[\(ComposePattern.space)]*:", ignoreCase: true)
  private static let onlyQuoteLine = ComposePattern(
    "^On .* wrote:[\(ComposePattern.space)]*\\z")
  private static let attribution = ComposePattern(
    "^On ([\(ComposePattern.word)]{3}, [\(ComposePattern.word)]{3} [0-9]{1,2}, [0-9]{4}) at "
      + "([0-9]{2}):([0-9]{2}), (?:(.*?) )?<([^<>\(ComposePattern.space)]+)> wrote:\\z")

  /// a draft's text read back: its mode from `subject` and `inReplyTo`, then for a reply the
  /// quote split off, and the signature split from what is left.
  public static func read(text: String?, subject: String, inReplyTo: String?) -> DraftText {
    let mode = mode(subject: subject, inReplyTo: inReplyTo)
    let split =
      mode == .reply ? splitDraftText(text) : (body: text, quote: nil)
    let (markdown, signature) = splitSignature(split.body ?? "")
    return DraftText(
      mode: mode, markdown: markdown, signature: signature, quoteText: split.quote)
  }

  /// a draft's mode: a reply when it answers a message, a forward when that reply's subject
  /// starts `Fwd:` or `Fw:`, else new.
  public static func mode(subject: String, inReplyTo: String?) -> DraftMode {
    if inReplyTo != nil {
      return forwardPrefix.test(JavaScriptText.trim(subject)) ? .forward : .reply
    } else {
      return .new
    }
  }

  /// a draft's plain text split into what was typed (signature included) and the quote this app
  /// put after it (attribution first), nil when there is none.
  public static func splitDraftText(_ text: String?) -> (body: String?, quote: String?) {
    guard let text else { return (nil, nil) }
    let normalizedFirst =
      text.split(separator: "\n", omittingEmptySubsequences: false).first
      .map { line in line.hasSuffix("\r") ? String(line.dropLast()) : String(line) } ?? ""
    // a reply with nothing typed and no signature is all quote, which splitQuotedText won't take.
    let onlyQuote = onlyQuoteLine.test(normalizedFirst)
    let split = ComposeQuote.splitQuotedText(onlyQuote ? ".\n\n\(text)" : text)
    if let quote = split.quote, quote.hasPrefix("On ") {
      return (onlyQuote ? "" : split.body, quote)
    } else {
      return (text, nil)
    }
  }

  /// a body's text and the signature after its last `-- ` line, if any, with the blank lines
  /// before the separator dropped.
  public static func splitSignature(_ text: String) -> (body: String, signature: String?) {
    let normalized = MimeEncoding.normalizeNewlines(text)
    let separator = ComposeMarkdown.signatureSeparator
    if let range = normalized.range(of: "\n\(separator)\n", options: .backwards) {
      return (
        trimTrailingNewlines(String(normalized[..<range.lowerBound])),
        String(normalized[range.upperBound...])
      )
    } else if normalized.hasPrefix("\(separator)\n") {
      return ("", String(normalized.dropFirst(separator.count + 1)))
    } else {
      return (trimTrailingNewlines(normalized), nil)
    }
  }

  /// a quote rebuilt from its plain text alone (`On …, Name <addr> wrote:` then `> ` lines), for
  /// a reopened draft whose replied-to message is gone; nil when the attribution doesn't read.
  public static func quoteFromText(_ quote: String, timeZone: TimeZone = .current)
    -> QuotedMessage?
  {
    var lines = MimeEncoding.normalizeNewlines(quote)
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let first = lines.isEmpty ? "" : lines.removeFirst()
    guard let match = attribution.firstMatch(JavaScriptText.trim(first)),
      let day = match.group(1), let hours = match.group(2).flatMap({ Int($0) }),
      let minutes = match.group(3).flatMap({ Int($0) }), let email = match.group(5)
    else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "MMM d, yyyy"
    guard let date = formatter.date(from: String(day.dropFirst(5))) else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    guard
      let when = calendar.date(bySettingHour: hours, minute: minutes, second: 0, of: date)
    else { return nil }
    let text = lines.map { line in
      line.hasPrefix("> ")
        ? String(line.dropFirst(2)) : line.hasPrefix(">") ? String(line.dropFirst()) : line
    }.joined(separator: "\n")
    return QuotedMessage(
      from: Mailbox(name: match.group(4) ?? "", email: email),
      date: Int64((when.timeIntervalSince1970 * 1000).rounded()),
      text: trimNewlines(text), html: nil)
  }

  private static func trimTrailingNewlines(_ text: String) -> String {
    String(text.reversed().drop { $0 == "\n" }.reversed())
  }

  private static func trimNewlines(_ text: String) -> String {
    trimTrailingNewlines(String(text.drop { $0 == "\n" }))
  }
}
