import Foundation

/// a file sent with a message.
public struct MimeAttachment: Sendable, Hashable {
  /// file name shown to the recipient.
  public let filename: String
  /// content type, such as `application/pdf`.
  public let mimeType: String
  /// contents.
  public let data: [UInt8]

  /// make an attachment.
  public init(filename: String, mimeType: String, data: [UInt8]) {
    self.filename = filename
    self.mimeType = mimeType
    self.data = data
  }
}

/// an image shown inside the HTML body, referenced there as `cid:<contentId>`.
public struct MimeInlineImage: Sendable, Hashable {
  /// file name shown to the recipient.
  public let filename: String
  /// content type, such as `image/png`.
  public let mimeType: String
  /// contents.
  public let data: [UInt8]
  /// content-ID without angle brackets.
  public let contentId: String

  /// make an inline image.
  public init(filename: String, mimeType: String, data: [UInt8], contentId: String) {
    self.filename = filename
    self.mimeType = mimeType
    self.data = data
    self.contentId = contentId
  }

  fileprivate var file: MimeAttachment {
    MimeAttachment(filename: filename, mimeType: mimeType, data: data)
  }
}

/// an iCalendar part sent beside the text, such as an RSVP.
public struct CalendarPart: Sendable, Hashable, Codable {
  /// iTIP method, such as `REPLY`.
  public let method: String
  /// the iCalendar text, CRLF line ends.
  public let content: String

  /// make a calendar part.
  public init(method: String, content: String) {
    self.method = method
    self.content = content
  }
}

/// everything a message is built from.
public struct ComposeInput: Sendable, Hashable {
  /// sender.
  public var from: Mailbox
  /// `To`.
  public var to: [Mailbox]
  /// `Cc`.
  public var cc: [Mailbox]
  /// `Bcc`, kept in the draft; Gmail and the server drop it from what recipients get.
  public var bcc: [Mailbox]
  /// decoded subject.
  public var subject: String
  /// body, markdown: the plain-text part.
  public var markdown: String
  /// body as the editor's HTML (``RichText/richToHtml(_:)`` of what it holds); nil to build it
  /// from `markdown`.
  public var html: String?
  /// signature, markdown; nil for none.
  public var signature: String?
  /// `In-Reply-To` id, or nil when not a reply (see ``ComposeReply/replyHeaders(_:)``).
  public var inReplyTo: String?
  /// `References` ids, oldest first; empty when not a reply.
  public var references: [String]
  /// the message a reply quotes, after the signature; nil for none.
  public var quote: QuotedMessage?
  /// images referenced from the body as `cid:`.
  public var inlineImages: [MimeInlineImage]
  /// attachments.
  public var attachments: [MimeAttachment]
  /// a text/calendar part added last to multipart/alternative; nil for none.
  public var calendar: CalendarPart?
  /// extra headers, already encoded (such as `Autocrypt`), placed before `MIME-Version`.
  public var extraHeaders: [HeaderLine]
  /// unique token for multipart boundaries, such as ``MimeEncoding/randomBoundary()``.
  ///
  /// boundaries are `=_<token>_<n>`.
  public var boundary: String

  /// make the input of a message.
  public init(
    from: Mailbox, to: [Mailbox] = [], cc: [Mailbox] = [], bcc: [Mailbox] = [],
    subject: String, markdown: String, html: String? = nil, signature: String? = nil,
    inReplyTo: String? = nil, references: [String] = [], quote: QuotedMessage? = nil,
    inlineImages: [MimeInlineImage] = [], attachments: [MimeAttachment] = [],
    calendar: CalendarPart? = nil, extraHeaders: [HeaderLine] = [], boundary: String
  ) {
    self.from = from
    self.to = to
    self.cc = cc
    self.bcc = bcc
    self.subject = subject
    self.markdown = markdown
    self.html = html
    self.signature = signature
    self.inReplyTo = inReplyTo
    self.references = references
    self.quote = quote
    self.inlineImages = inlineImages
    self.attachments = attachments
    self.calendar = calendar
    self.extraHeaders = extraHeaders
    self.boundary = boundary
  }
}

/// a header value that can't be written as it is: it holds a line break or another control
/// character.
public struct InvalidHeaderError: Error, Sendable, Hashable, CustomStringConvertible {
  /// the header's name.
  public let header: String

  /// make an error for the header `header`.
  public init(header: String) {
    self.header = header
  }

  /// what went wrong.
  public var description: String { "The \(header) header holds a control character" }
}

/// building a message as RFC 5322 text (`shared/src/compose/mime.ts`).
public enum ComposeMime {
  /// the largest message Gmail takes as a draft, in bytes of the built message.
  public static let maxMessageBytes: Int64 = 35 * 1024 * 1024

  /// bytes a file of `bytes` adds to a built message once base64-encoded in 76-character lines.
  public static func encodedSize(_ bytes: Int64) -> Int64 {
    let base64Length = (bytes + 2) / 3 * 4
    return base64Length + base64Length / 76 * 2
  }

  // any control character but tab, which may stand in a header value.
  private static func hasControl(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
      scalar != "\t" && scalar.properties.generalCategory == .control
    }
  }

  // `foldHeader(name, value)`, refusing a value with a control character other than tab.
  private static func header(_ name: String, _ value: String) throws(InvalidHeaderError)
    -> String
  {
    if hasControl(name) || hasControl(value) { throw InvalidHeaderError(header: name) }
    return MimeEncoding.foldHeader(name, value)
  }

  private struct Part {
    let headers: [String]
    let body: String
  }

  private static func textPart(_ subtype: String, _ content: String) -> Part {
    Part(
      headers: [
        "Content-Type: text/\(subtype); charset=UTF-8",
        "Content-Transfer-Encoding: quoted-printable",
      ], body: MimeEncoding.quotedPrintable(content))
  }

  private static func calendarPart(_ calendar: CalendarPart) throws(InvalidHeaderError) -> Part {
    Part(
      headers: [
        try header("Content-Type", "text/calendar; charset=UTF-8; method=\(calendar.method)"),
        "Content-Transfer-Encoding: base64",
      ], body: MimeEncoding.base64Lines(MimeEncoding.utf8(calendar.content)))
  }

  private static let unreserved = Set(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~".utf8)

  // `encodeURIComponent`, and `'()*!` encoded too (RFC 5987).
  private static func percentEncoded(_ value: String) -> String {
    var out = ""
    for byte in value.utf8 {
      if unreserved.contains(byte) {
        out.unicodeScalars.append(Unicode.Scalar(byte))
      } else {
        out += String(format: "%%%02X", byte)
      }
    }
    return out
  }

  // `name="…"` for Content-Type: quoted when ASCII, else RFC 2047 words inside quotes (what mail
  // clients read).
  private static func nameParameter(_ filename: String) -> String {
    if MimeEncoding.isPrintableAscii(filename) {
      "name=\(ComposeAddress.quotedString(filename))"
    } else {
      "name=\"\(MimeEncoding.encodedWords(filename).joined(separator: " "))\""
    }
  }

  // `filename="…"` when ASCII, else RFC 2231 `filename*=UTF-8''…`.
  private static func filenameParameter(_ filename: String) -> String {
    if MimeEncoding.isPrintableAscii(filename) {
      "filename=\(ComposeAddress.quotedString(filename))"
    } else {
      "filename*=UTF-8''\(percentEncoded(filename))"
    }
  }

  private static func filePart(_ file: MimeAttachment, _ disposition: String, _ contentId: String?)
    throws(InvalidHeaderError) -> Part
  {
    var headers = [
      try header("Content-Type", "\(file.mimeType); \(nameParameter(file.filename))"),
      try header("Content-Disposition", "\(disposition); \(filenameParameter(file.filename))"),
    ]
    if let contentId { headers.append(try header("Content-ID", "<\(contentId)>")) }
    headers.append("Content-Transfer-Encoding: base64")
    return Part(headers: headers, body: MimeEncoding.base64Lines(file.data))
  }

  private static func multipart(_ subtype: String, _ boundary: String, _ parts: [Part])
    throws(InvalidHeaderError) -> Part
  {
    let related = subtype == "related" ? "; type=\"multipart/alternative\"" : ""
    var lines: [String] = []
    for part in parts {
      lines.append("--\(boundary)")
      lines += part.headers
      lines += ["", part.body]
    }
    lines.append("--\(boundary)--")
    return Part(
      headers: [
        try header("Content-Type", "multipart/\(subtype); boundary=\"\(boundary)\"\(related)")
      ], body: lines.joined(separator: MimeEncoding.crlf))
  }

  /// build a message as RFC 5322 text with CRLF line breaks, ready for Gmail's `drafts.create`
  /// (``MimeEncoding/gmailRaw(_:)`` of it as `message.raw`).
  ///
  /// Structure, outermost first, each level only when needed: `multipart/mixed` (attachments) →
  /// `multipart/related` (inline images, `cid:`; `type="multipart/alternative"`) →
  /// `multipart/alternative` (`text/plain`, `text/html`, then `text/calendar` when `calendar` is
  /// set, base64). Text parts are UTF-8 quoted-printable; files are base64 in 76-character lines.
  /// Boundaries are `=_<boundary>_0` for the outermost multipart, `_1`, `_2` inward.
  ///
  /// Headers, in order: From, To, Cc, Bcc (each only when non-empty), Subject, In-Reply-To and
  /// References (replies only), `extraHeaders`, MIME-Version, then the body's Content-Type. No
  /// `Date` or `Message-ID`: Gmail adds both, and the server sets them for mail sent through
  /// Resend. A quote's attribution is in `timeZone`.
  ///
  /// Throws ``InvalidAddressError`` for an address that can't be written, and
  /// ``InvalidHeaderError`` when any header value (In-Reply-To, References and `extraHeaders`
  /// included) holds a line break or another control character but tab.
  public static func buildMime(_ input: ComposeInput, timeZone: TimeZone = .current) throws
    -> String
  {
    let parts = ComposeMarkdown.bodyParts(
      input.markdown, signature: input.signature, quote: input.quote, bodyHtml: input.html,
      timeZone: timeZone)
    var boundaries = 0
    func nextBoundary() -> String {
      let boundary = "=_\(input.boundary)_\(boundaries)"
      boundaries += 1
      return boundary
    }
    var levels: [String] = []
    if !input.attachments.isEmpty { levels.append("mixed") }
    if !input.inlineImages.isEmpty { levels.append("related") }
    let outer = levels.map { _ in nextBoundary() }
    var alternatives = [textPart("plain", parts.text), textPart("html", parts.html)]
    if let calendar = input.calendar { alternatives.append(try calendarPart(calendar)) }
    var body = try multipart("alternative", nextBoundary(), alternatives)
    for level in levels.indices.reversed() {
      if levels[level] == "related" {
        body = try multipart(
          "related", outer[level],
          [body]
            + input.inlineImages.map { image throws(InvalidHeaderError) in
              try filePart(image.file, "inline", image.contentId)
            })
      } else {
        body = try multipart(
          "mixed", outer[level],
          [body]
            + input.attachments.map { file throws(InvalidHeaderError) in
              try filePart(file, "attachment", nil)
            })
      }
    }

    var headers = [try header("From", ComposeAddress.formatAddressList([input.from]))]
    if !input.to.isEmpty {
      headers.append(try header("To", ComposeAddress.formatAddressList(input.to)))
    }
    if !input.cc.isEmpty {
      headers.append(try header("Cc", ComposeAddress.formatAddressList(input.cc)))
    }
    if !input.bcc.isEmpty {
      headers.append(try header("Bcc", ComposeAddress.formatAddressList(input.bcc)))
    }
    headers.append(try header("Subject", MimeEncoding.encodeHeaderText(input.subject)))
    if let inReplyTo = input.inReplyTo {
      headers.append(try header("In-Reply-To", inReplyTo))
    }
    if !input.references.isEmpty {
      headers.append(try header("References", input.references.joined(separator: " ")))
    }
    for extra in input.extraHeaders {
      headers.append(try header(extra.name, extra.value))
    }
    headers.append("MIME-Version: 1.0")
    headers += body.headers
    return (headers + ["", body.body]).joined(separator: MimeEncoding.crlf) + MimeEncoding.crlf
  }
}
