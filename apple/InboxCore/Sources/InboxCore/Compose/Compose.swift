import Foundation

/// building the messages the composer saves and sends, as `shared/src/compose/index.ts` gathers it:
/// the entry point for the app.
///
/// A message is a ``ComposeInput`` (sender, recipients, subject, the body as markdown and
/// optionally the editor's HTML, a signature, a quoted original, files) built into RFC 822 text
/// by ``buildMime(_:timeZone:)``, and into Gmail's `message.raw` by ``gmailRaw(_:timeZone:)``.
/// A reply takes its subject and threading headers from ``answerHeaders(_:forward:)`` and its
/// recipients from ``replyRecipients(_:ownAddresses:replyAll:)``. The rules live in
/// ``ComposeMime``, ``ComposeMarkdown``, ``ComposeQuote``, ``ComposeReply``, ``RichText`` and
/// ``RichLinks``, with the encodings in ``MimeEncoding`` and addresses in ``ComposeAddress``.
///
/// ```swift
/// let input = ComposeInput(
///   from: Mailbox(name: "Ana", email: "ana@example.com"),
///   to: [Mailbox(name: "Bob", email: "bob@example.com")],
///   subject: "Lunch?", markdown: "Friday *works*.", boundary: MimeEncoding.randomBoundary())
/// let raw = try Compose.gmailRaw(input)  // for drafts.create, drafts.update or messages.send
/// ```
public enum Compose {
  /// build a message as RFC 5322 text with CRLF line breaks
  /// (``ComposeMime/buildMime(_:timeZone:)``).
  public static func buildMime(_ input: ComposeInput, timeZone: TimeZone = .current) throws
    -> String
  {
    try ComposeMime.buildMime(input, timeZone: timeZone)
  }

  /// what the user is told when building a message failed on an address or a header, or nil
  /// when `error` is neither (Android's core `buildProblem`).
  public static func buildProblem(_ error: any Error) -> String? {
    ComposeAddress.addressProblem(error)
      ?? (error as? InvalidHeaderError).map {
        "The message's \($0.header) header can't be sent safely."
      }
  }

  /// build a message as Gmail's `message.raw`: base64url of its RFC 5322 text, unpadded.
  public static func gmailRaw(_ input: ComposeInput, timeZone: TimeZone = .current) throws
    -> String
  {
    MimeEncoding.gmailRaw(try ComposeMime.buildMime(input, timeZone: timeZone))
  }

  /// give the HTML and plain-text parts of a body
  /// (``ComposeMarkdown/bodyParts(_:signature:quote:bodyHtml:timeZone:)``).
  public static func bodyParts(
    _ body: String, signature: String?, quote: QuotedMessage? = nil, bodyHtml: String? = nil,
    timeZone: TimeZone = .current
  ) -> BodyParts {
    ComposeMarkdown.bodyParts(
      body, signature: signature, quote: quote, bodyHtml: bodyHtml, timeZone: timeZone)
  }

  /// give a reply's or forward's subject and threading headers
  /// (``ComposeReply/answerHeaders(_:forward:)``).
  public static func answerHeaders(_ source: ReplySource, forward: Bool) -> AnswerHeaders {
    ComposeReply.answerHeaders(source, forward: forward)
  }

  /// give a reply's recipients (``ComposeReply/replyRecipients(_:ownAddresses:replyAll:)``).
  public static func replyRecipients(
    _ original: ReplyParticipants, ownAddresses: [String], replyAll: Bool
  ) -> ReplyRecipients {
    ComposeReply.replyRecipients(original, ownAddresses: ownAddresses, replyAll: replyAll)
  }

  /// give who a reply to a Gmail message weighs (``ComposeReply/replyParticipants(_:)``).
  public static func replyParticipants(_ message: GmailMessage) -> ReplyParticipants {
    ComposeReply.replyParticipants(message)
  }

  /// tell whether answering offers Reply all (``ComposeReply/offersReplyAll(_:ownAddresses:)``).
  public static func offersReplyAll(_ original: ReplyParticipants, ownAddresses: [String])
    -> Bool
  {
    ComposeReply.offersReplyAll(original, ownAddresses: ownAddresses)
  }

  /// give the address to reply from (``ComposeReply/replyFromAddress(_:ownAddresses:fallback:)``).
  public static func replyFromAddress(
    _ original: ReplyParticipants, ownAddresses: [String], fallback: String
  ) -> String {
    ComposeReply.replyFromAddress(original, ownAddresses: ownAddresses, fallback: fallback)
  }

  /// give the Content-IDs a quoted original's HTML uses, to attach again
  /// (``ComposeQuote/quotedContentIds(_:)``).
  public static func quotedContentIds(_ html: String?) -> [String] {
    ComposeQuote.quotedContentIds(html)
  }

  /// read the composer's markdown as rich text (``RichText/markdownToRich(_:bareLinks:)``).
  public static func markdownToRich(_ markdown: String, bareLinks: Bool = true) -> [RichBlock] {
    RichText.markdownToRich(markdown, bareLinks: bareLinks)
  }

  /// write rich text as the message's markdown (``RichText/richToMarkdown(_:)``).
  public static func richToMarkdown(_ blocks: [RichBlock]) -> String {
    RichText.richToMarkdown(blocks)
  }

  /// write rich text as the message's HTML (``RichText/richToHtml(_:)``).
  public static func richToHtml(_ blocks: [RichBlock]) -> String {
    RichText.richToHtml(blocks)
  }

  /// give a reopened draft's markdown its links back from its HTML part
  /// (``RichText/draftLinks(_:html:)``).
  public static func draftLinks(_ markdown: String, html: String?) -> String {
    RichText.draftLinks(markdown, html: html)
  }

  /// split a received plain-text body from the quote trailing it
  /// (``ComposeQuote/splitQuotedText(_:)``).
  public static func splitQuotedText(_ text: String) -> QuoteSplit {
    ComposeQuote.splitQuotedText(text)
  }

  /// split a received HTML body from the quote trailing it (``ComposeQuote/splitQuotedHtml(_:)``).
  public static func splitQuotedHtml(_ html: String) -> QuoteSplit {
    ComposeQuote.splitQuotedHtml(html)
  }
}
