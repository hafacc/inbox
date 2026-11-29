import Foundation

/// one header of a MIME part.
public struct MimeHeader: Sendable, Hashable, Codable {
  /// field name as written.
  public let name: String
  /// field value.
  public let value: String

  /// make a header from its name and value.
  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

/// a MIME part's content, as Gmail's API gives it.
public struct MimePartBody: Sendable, Hashable, Codable {
  /// id to fetch the content by, when Gmail didn't send it inline.
  public let attachmentId: String?
  /// size in bytes.
  public let size: Int64
  /// Base64url content, when Gmail sent it inline.
  public let data: String?

  /// make a body from its id, size and data.
  public init(attachmentId: String? = nil, size: Int64, data: String? = nil) {
    self.attachmentId = attachmentId
    self.size = size
    self.data = data
  }
}

/// a node of a Gmail message's MIME tree, as Gmail's API gives it (`format=full` payloads).
public struct MimePart: Sendable, Hashable, Codable {
  /// place in the message's tree (`0`, `1.2`).
  public let partId: String?
  /// content type, such as `text/html`.
  public let mimeType: String
  /// file name, empty or missing when none.
  public let filename: String?
  /// the part's headers.
  public let headers: [MimeHeader]?
  /// the part's content.
  public let body: MimePartBody?
  /// child parts of a multipart.
  public let parts: [MimePart]?

  /// make a part from its fields.
  public init(
    partId: String? = nil, mimeType: String, filename: String? = nil,
    headers: [MimeHeader]? = nil, body: MimePartBody? = nil, parts: [MimePart]? = nil
  ) {
    self.partId = partId
    self.mimeType = mimeType
    self.filename = filename
    self.headers = headers
    self.body = body
    self.parts = parts
  }
}

/// a downloadable attachment of a message (`Attachment` of `shared/src/mime.ts`).
public struct MessageAttachment: Sendable, Hashable, Codable {
  /// place in the message's tree, which unlike `attachmentId` stays the same on every fetch.
  public let partId: String
  /// file name.
  public let filename: String
  /// content type.
  public let mimeType: String
  /// size in bytes, as Gmail gives it.
  public let size: Int64
  /// id to fetch the data by, or nil when Gmail sent it inline.
  public let attachmentId: String?
  /// Base64url data when Gmail sent it inline with the message, else nil.
  public let data: String?
}

/// an inline part referenced from the HTML body by `cid:`.
public struct InlinePart: Sendable, Hashable, Codable {
  /// place in the message's tree, which unlike `attachmentId` stays the same on every fetch.
  public let partId: String
  /// `Content-ID` without its angle brackets, as `cid:` names it.
  public let contentId: String
  /// content type.
  public let mimeType: String
  /// file name, or "" when it has none.
  public let filename: String
  /// size in bytes, as Gmail gives it.
  public let size: Int64
  /// id to fetch the data by, or nil when Gmail sent it inline.
  public let attachmentId: String?
  /// Base64url data when Gmail sent it inline with the message, else nil.
  public let data: String?
}

/// a message's iCalendar part (an invite or an answer to one), to read or fetch.
public struct MessageCalendarPart: Sendable, Hashable, Codable {
  /// place in the message's tree, which unlike `attachmentId` stays the same on every fetch.
  public let partId: String
  /// Base64url data when Gmail sent it inline with the message, else nil.
  public let data: String?
  /// id to fetch the data by, or nil when Gmail sent it inline.
  public let attachmentId: String?
  /// the part's `charset`, lower-cased; `utf-8` when it names none.
  public let charset: String
}

/// the readable parts of one message.
public struct MessageBody: Sendable, Hashable, Codable {
  /// HTML body, or nil when there is none.
  public let html: String?
  /// plain-text body, or nil when there is none.
  public let text: String?
  /// downloadable attachments.
  public let attachments: [MessageAttachment]
  /// parts the HTML body shows by `cid:`.
  public let inline: [InlinePart]
  /// the iCalendar part, or nil when there is none.
  public let calendar: MessageCalendarPart?
}

/// reading Gmail's MIME trees.
///
/// bodies, attachments, inline and calendar parts, charsets, address headers and snippet entities
/// (`shared/src/mime.ts`). Charsets follow the WHATWG Encoding Standard, as web's `TextDecoder`
/// reads them.
public enum Mime {
  /// decode Gmail's base64url (with or without padding, `-` and `_`) into bytes; empty when it
  /// isn't base64.
  public static func decodeBase64Url(_ data: String) -> [UInt8] {
    var base64 = String.UnicodeScalarView()
    for scalar in data.unicodeScalars {
      if scalar == "-" {
        base64.append("+")
      } else if scalar == "_" {
        base64.append("/")
      } else if scalar != "=" && !JavaScriptText.isWhitespace(scalar) {
        base64.append(scalar)
      }
    }
    let padding = String(repeating: "=", count: (4 - base64.count % 4) % 4)
    return Data(base64Encoded: String(base64) + padding).map { decoded in Array(decoded) } ?? []
  }

  /// turn bytes into standard base64, for `data:` URLs.
  public static func bytesToBase64(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString()
  }

  /// decode bytes in the charset a label names, as the WHATWG Encoding Standard reads labels: so
  /// `iso-8859-1` and `us-ascii` mean windows-1252, a leading byte order mark goes, and a label it
  /// doesn't know (or one it maps to "replacement") reads as UTF-8.
  public static func decodeText(_ bytes: [UInt8], charset: String = "utf-8") -> String {
    TextDecoding.decode(bytes, label: charset)
  }

  /// decode base64url text in the given charset (see ``decodeText(_:charset:)``).
  public static func decodeBase64UrlText(_ data: String, charset: String = "utf-8") -> String {
    decodeText(decodeBase64Url(data), charset: charset)
  }

  /// look a header up case-insensitively; the first match wins.
  public static func headerValue(_ headers: [MimeHeader]?, _ name: String) -> String? {
    let wanted = name.lowercased()
    return headers?.first { header in header.name.lowercased() == wanted }?.value
  }

  /// the `charset` parameter of a Content-Type value, lower-cased; UTF-8 when absent.
  public static func charsetOf(_ contentType: String?) -> String {
    let pattern = /charset\s*=\s*"?([^";\s]+)"?/.ignoresCase()
    if let match = (contentType ?? "").firstMatch(of: pattern) {
      return String(match.1).lowercased()
    } else {
      return "utf-8"
    }
  }

  /// visit every part of a MIME tree depth-first, parents before children.
  public static func walkParts(
    _ root: MimePart, _ visit: (_ part: MimePart, _ ancestors: [MimePart]) -> Void
  ) {
    func walk(_ part: MimePart, _ ancestors: [MimePart]) {
      visit(part, ancestors)
      for child in part.parts ?? [] { walk(child, ancestors + [part]) }
    }
    walk(root, [])
  }

  private static func isAttachmentDisposition(_ part: MimePart) -> Bool {
    let disposition = headerValue(part.headers, "Content-Disposition") ?? ""
    return disposition.firstMatch(of: /^\s*attachment/.ignoresCase()) != nil
  }

  private static func contentIdOf(_ part: MimePart) -> String? {
    guard let raw = headerValue(part.headers, "Content-ID"), !raw.isEmpty else { return nil }
    var trimmed = JavaScriptText.trim(raw)
    if trimmed.hasPrefix("<") { trimmed.removeFirst() }
    if trimmed.hasSuffix(">") { trimmed.removeLast() }
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func partText(_ part: MimePart) -> String {
    if let data = part.body?.data, !data.isEmpty {
      return decodeBase64UrlText(
        data, charset: charsetOf(headerValue(part.headers, "Content-Type")))
    } else {
      return ""
    }
  }

  private static let calendarTypes: Set<String> = ["text/calendar", "application/ics"]

  /// pull the HTML and plain-text bodies, attachments, `cid:` parts and invite out of a message.
  ///
  /// The first `text/html` and first `text/plain` that aren't attachments win (so the main
  /// `multipart/alternative` beats a forwarded message further down). A non-text part with a
  /// Content-ID that isn't marked as an attachment is inline; any other part with a filename or
  /// an attachment disposition is an attachment. The invite is the first `text/calendar` part
  /// that isn't a file, else the first calendar file (`text/calendar` or `application/ics`),
  /// which also lists as an attachment; a calendar part with neither data nor an attachment id is
  /// skipped.
  ///
  /// ```swift
  /// let body = Mime.extractBody(message.payload)
  /// let clean = EmailHtml.cleanMessageHtml(body.html ?? "", cidUrls: [:])
  /// ```
  public static func extractBody(_ payload: MimePart) -> MessageBody {
    var html: String?
    var text: String?
    var attachments: [MessageAttachment] = []
    var inline: [InlinePart] = []
    var calendar: MessageCalendarPart?
    var calendarFile: MessageCalendarPart?
    walkParts(payload) { part, _ in
      let mimeType = part.mimeType.lowercased()
      if mimeType.hasPrefix("multipart/") { return }
      let partId = part.partId ?? ""
      let filename = part.filename ?? ""
      let asAttachment = isAttachmentDisposition(part)
      let data = part.body?.data
      let attachmentId = part.body?.attachmentId
      if calendarTypes.contains(mimeType) {
        let named = !filename.isEmpty || asAttachment
        if data != nil || attachmentId != nil {
          let found = MessageCalendarPart(
            partId: partId, data: data, attachmentId: attachmentId,
            charset: charsetOf(headerValue(part.headers, "Content-Type")))
          if !named && mimeType == "text/calendar" {
            calendar = calendar ?? found
          } else {
            calendarFile = calendarFile ?? found
          }
        }
        if !named { return }
      }
      let contentId = contentIdOf(part)
      let size = part.body?.size ?? 0
      if let contentId, !asAttachment, !mimeType.hasPrefix("text/") {
        inline.append(
          InlinePart(
            partId: partId, contentId: contentId, mimeType: mimeType, filename: filename,
            size: size, attachmentId: attachmentId, data: data))
      } else if !filename.isEmpty || asAttachment {
        attachments.append(
          MessageAttachment(
            partId: partId, filename: filename.isEmpty ? "attachment" : filename,
            mimeType: mimeType, size: size, attachmentId: attachmentId, data: data))
      } else if mimeType == "text/html" && html == nil {
        html = partText(part)
      } else if mimeType == "text/plain" && text == nil {
        text = partText(part)
      }
    }
    return MessageBody(
      html: html, text: text, attachments: attachments, inline: inline,
      calendar: calendar ?? calendarFile)
  }

  /// split an address list into one string per mailbox, on commas outside quoted strings, comments
  /// and angle brackets.
  ///
  /// A group (`Friends: a@x.example, b@x.example;`) gives its members, without its name; a colon
  /// after an `@` doesn't start one.
  private static func splitAddresses(_ value: String) -> [String] {
    var out: [String] = []
    var current = String.UnicodeScalarView()
    var quoted = false
    var escaped = false
    var comment = 0
    var angled = false
    for character in value.unicodeScalars {
      if escaped {
        escaped = false
        current.append(character)
        continue
      }
      if (quoted || comment > 0) && character == "\\" {
        escaped = true
        current.append(character)
        continue
      }
      if quoted {
        if character == "\"" { quoted = false }
      } else if comment > 0 {
        if character == "(" {
          comment += 1
        } else if character == ")" {
          comment -= 1
        }
      } else if angled {
        if character == ">" { angled = false }
      } else if character == "\"" {
        quoted = true
      } else if character == "(" {
        comment = 1
      } else if character == "<" {
        angled = true
      } else if character == ":" && !current.contains("@") {
        current = String.UnicodeScalarView()
        continue
      } else if character == "," || character == ";" {
        out.append(String(current))
        current = String.UnicodeScalarView()
        continue
      }
      current.append(character)
    }
    out.append(String(current))
    return out.map(JavaScriptText.trim).filter { entry in !entry.isEmpty }
  }

  /// text with each run of whitespace that breaks a line as a plain space, and the ends trimmed.
  private static func oneLine(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    var run = String.UnicodeScalarView()
    var runBreaks = false
    func flush() {
      if runBreaks {
        out.append(" ")
      } else {
        out.append(contentsOf: run)
      }
      run = String.UnicodeScalarView()
      runBreaks = false
    }
    for scalar in text.unicodeScalars {
      if JavaScriptText.isWhitespace(scalar) {
        run.append(scalar)
        if scalar == "\r" || scalar == "\n" { runBreaks = true }
      } else {
        flush()
        out.append(scalar)
      }
    }
    flush()
    return JavaScriptText.trim(String(out))
  }

  /// parse one mailbox such as `"Chen, Maya" <maya@example.com>`, `maya@example.com` or
  /// `maya@example.com (Maya Chen)`.
  ///
  /// The address is what the last `<…>` holds, else everything outside quotes and comments, as
  /// `addressKey` gives it. The name is the text before the `<…>` with its quotes and backslash
  /// escapes undone, else the first comment; line breaks in it read as spaces.
  public static func parseAddress(_ value: String) -> Mailbox {
    var phrase = String.UnicodeScalarView()
    var angle: String.UnicodeScalarView?
    var firstComment: String?
    var commentText = String.UnicodeScalarView()
    var quoted = false
    var escaped = false
    var comment = 0
    var angled = false
    for character in value.unicodeScalars {
      if escaped {
        escaped = false
        if comment > 0 {
          commentText.append(character)
        } else {
          phrase.append(character)
        }
      } else if (quoted || comment > 0) && character == "\\" {
        escaped = true
      } else if quoted {
        if character == "\"" {
          quoted = false
        } else {
          phrase.append(character)
        }
      } else if comment > 0 {
        if character == "(" {
          comment += 1
        } else if character == ")" {
          comment -= 1
        }
        if comment == 0 {
          firstComment = firstComment ?? String(commentText)
          commentText = String.UnicodeScalarView()
        } else {
          commentText.append(character)
        }
      } else if angled {
        if character == ">" {
          angled = false
        } else {
          angle?.append(character)
        }
      } else if character == "\"" {
        quoted = true
      } else if character == "(" {
        comment = 1
      } else if character == "<" {
        angled = true
        angle = String.UnicodeScalarView()
      } else {
        phrase.append(character)
      }
    }
    if comment > 0 { firstComment = firstComment ?? String(commentText) }
    let commentName = oneLine(firstComment ?? "")
    if let angle {
      let name = oneLine(String(phrase))
      return Mailbox(
        name: name.isEmpty ? commentName : name, email: PlainAddress.addressKey(String(angle)))
    } else {
      return Mailbox(name: commentName, email: PlainAddress.addressKey(String(phrase)))
    }
  }

  /// parse a To/Cc/From header into people.
  public static func parseAddressList(_ value: String?) -> [Mailbox] {
    if let value, !value.isEmpty {
      return splitAddresses(value).map(parseAddress).filter { person in
        !person.email.isEmpty || !person.name.isEmpty
      }
    } else {
      return []
    }
  }

  private static let namedEntities: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
  ]

  private static func numericReference(_ digits: Substring, radix: Int) -> String {
    let significant = digits.drop { digit in digit == "0" }
    // anything past 8 significant digits is past U+10FFFF in either radix.
    let code =
      significant.count > 8
      ? UInt64.max : UInt64(significant.isEmpty ? "0" : significant, radix: radix) ?? 0
    if code == 0 || code > 0x10FFFF || (0xD800...0xDFFF).contains(code) {
      return "\u{FFFD}"
    } else if (0x80...0x9F).contains(code) {
      return String(TextDecoding.windows1252High(UInt8(code)))
    } else {
      return Unicode.Scalar(UInt32(code)).map { scalar in String(scalar) } ?? "\u{FFFD}"
    }
  }

  /// decode the HTML entities Gmail leaves in snippets: a few named ones (others stay as written)
  /// and numeric ones, which read as HTML reads them: 0, surrogates and anything past U+10FFFF as
  /// U+FFFD, and 0x80–0x9F as windows-1252.
  public static func decodeEntities(_ value: String) -> String {
    let pattern = /&(?:#[xX]([0-9a-fA-F]+)|#([0-9]+)|([a-zA-Z]+));/
    return value.replacing(pattern) { match in
      if let hex = match.1 {
        numericReference(hex, radix: 16)
      } else if let decimal = match.2 {
        numericReference(decimal, radix: 10)
      } else {
        namedEntities[String(match.3 ?? "").lowercased()] ?? String(match.0)
      }
    }
  }
}
