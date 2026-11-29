import Foundation

/// the two readable versions of a message body.
public struct BodyParts: Sendable, Hashable {
  /// the `text/html` part.
  public let html: String
  /// the `text/plain` part, LF line breaks.
  public let text: String

  /// make body parts.
  public init(html: String, text: String) {
    self.html = html
    self.text = text
  }
}

/// a message body's HTML and plain-text parts from markdown (`shared/src/compose/markdown.ts`).
public enum ComposeMarkdown {
  /// separator line between body and signature in the plain-text part ("dash dash space").
  public static let signatureSeparator = "-- "

  /// markdown as an HTML fragment, rendered from ``markdownToText(_:)`` so both parts start from
  /// the same trimmed lines: read as rich text by ``RichText/markdownToRich(_:bareLinks:)`` (bare
  /// web addresses linked with `bareLinks`, as for a signature; not for the composer's own
  /// markdown, which writes its links out) and written by ``RichText/richToHtml(_:)``.
  public static func markdownToHtml(_ source: String, bareLinks: Bool = true) -> String {
    RichText.richToHtml(RichText.markdownToRich(markdownToText(source), bareLinks: bareLinks))
  }

  /// markdown as its plain-text alternative: the source as typed, LF breaks, trailing spaces and
  /// blank lines trimmed.
  public static func markdownToText(_ source: String) -> String {
    Format.trimLines(source)
  }

  /// the HTML and plain-text parts of a body with an optional signature (both markdown) and, for a
  /// reply, the quoted original.
  ///
  /// HTML: `<div dir="auto">` + body (`bodyHtml`, the editor's HTML of it, when given) + `</div>`,
  /// then `<div class="signature">` + signature + `</div>`, then for a reply `<br>` and
  /// ``ComposeQuote/quoteHtml(_:timeZone:)``. Text: body (``RichText/plainLinks(_:)``), then a
  /// blank line, `-- `, and the signature (``RichText/plainLinks(_:)`` too); then for a reply a
  /// blank line and ``ComposeQuote/quoteText(_:timeZone:)``. An empty or blank signature adds
  /// nothing. The quote's attribution is in `timeZone`.
  public static func bodyParts(
    _ body: String, signature: String?, quote: QuotedMessage? = nil, bodyHtml: String? = nil,
    timeZone: TimeZone = .current
  ) -> BodyParts {
    let sign = signature.map(markdownToText) ?? ""
    var html = "<div dir=\"auto\">\(bodyHtml ?? markdownToHtml(body, bareLinks: false))</div>"
    var text = RichText.plainLinks(markdownToText(body))
    if !sign.isEmpty {
      html += "<div class=\"signature\">\(markdownToHtml(sign))</div>"
      text =
        "\(text.isEmpty ? "" : "\(text)\n\n")\(signatureSeparator)\n\(RichText.plainLinks(sign))"
    }
    if let quote {
      html += "<br>\(ComposeQuote.quoteHtml(quote, timeZone: timeZone))"
      text =
        "\(text.isEmpty ? "" : "\(text)\n\n")\(ComposeQuote.quoteText(quote, timeZone: timeZone))"
    }
    return BodyParts(html: html, text: text)
  }

  private static let selfClosing = ComposePattern("[\(ComposePattern.space)]*/>")
  private static let spaceBetweenTags = ComposePattern(">[\(ComposePattern.space)]+<")

  /// HTML reduced to the form fixtures compare: self-closing slashes dropped (`<br />` → `<br>`),
  /// `&#39;` read as `'`, whitespace between tags removed, ends trimmed.
  public static func normalizeHtml(_ html: String) -> String {
    var normalized = selfClosing.replacing(html, with: ">")
    normalized = normalized.replacingOccurrences(of: "&#39;", with: "'")
    normalized = spaceBetweenTags.replacing(normalized, with: "><")
    return JavaScriptText.trim(normalized)
  }
}
