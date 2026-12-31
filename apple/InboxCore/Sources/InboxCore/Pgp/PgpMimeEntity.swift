import Foundation

/// one MIME entity read from message bytes: a whole message, or a part of one.
///
/// Every entity of a tree shares the parsed bytes; ``raw`` and ``rawBody`` are cut from them.
public struct MimeEntity: Sendable, Hashable {
  /// header fields in order: names as written, values unfolded and trimmed, still encoded (one
  /// character per byte).
  public let headers: [MimeHeader]
  /// media type, lower-case (`text/plain` when absent).
  public let type: String
  /// content-Type parameters, names lower-case.
  public let params: [String: String]
  /// child parts of a multipart, else empty.
  public let parts: [MimeEntity]
  private let source: [UInt8]
  private let start: Int
  private let bodyStart: Int
  private let end: Int

  fileprivate init(
    headers: [MimeHeader], type: String, params: [String: String], parts: [MimeEntity],
    source: [UInt8], start: Int, bodyStart: Int, end: Int
  ) {
    self.headers = headers
    self.type = type
    self.params = params
    self.parts = parts
    self.source = source
    self.start = start
    self.bodyStart = bodyStart
    self.end = end
  }

  /// the body as sent, before transfer decoding.
  public var rawBody: [UInt8] { Array(source[bodyStart..<end]) }

  /// the whole entity as sent (headers and body).
  public var raw: [UInt8] { Array(source[start..<end]) }

  /// the value of the first header with this name, case-insensitive.
  public func header(_ name: String) -> String? {
    headers.first { field in field.name.caseInsensitiveCompare(name) == .orderedSame }?.value
  }
}

/// a parsed Content-Type: media type and parameters.
public struct ContentType: Sendable, Hashable {
  /// media type, lower-case.
  public let type: String
  /// parameters, names lower-case.
  public let params: [String: String]
}

/// one header field with its lines as written (folds joined by CRLF) and its unfolded value.
struct HeaderField {
  let name: String
  let text: String
  let value: String
}

private let carriageReturn = UInt8(ascii: "\r")
private let lineFeed = UInt8(ascii: "\n")

// a small MIME reader for decrypted and encrypted messages; a port of shared/src/pgp/mime.ts.
// Works on bytes so signed parts can be checked byte for byte.
extension Pgp {
  private static let maxDepth = 20

  /// the first blank line (`\r?\n\r?\n`) in bytes[start..<end], as a range.
  static func blankLine(_ bytes: [UInt8], from start: Int, to end: Int) -> Range<Int>? {
    var index = start
    while index < end {
      var cursor = index
      if bytes[cursor] == carriageReturn { cursor += 1 }
      if cursor < end && bytes[cursor] == lineFeed {
        cursor += 1
        if cursor < end && bytes[cursor] == carriageReturn { cursor += 1 }
        if cursor < end && bytes[cursor] == lineFeed { return index..<cursor + 1 }
      }
      index += 1
    }
    return nil
  }

  /// text split at line breaks (CRLF or LF).
  static func lines(_ text: String) -> [String] {
    var lines: [String] = []
    var current = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      if scalar == "\n" {
        if current.last == "\r" { current.removeLast() }
        lines.append(String(current))
        current = String.UnicodeScalarView()
      } else {
        current.append(scalar)
      }
    }
    lines.append(String(current))
    return lines
  }

  /// text with every line break (CRLF or LF) written CRLF.
  static func crlfLines(_ text: String) -> String {
    lines(text).joined(separator: MimeEncoding.crlf)
  }

  private static func trimmed<Text: StringProtocol>(_ text: Text) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// header fields of a header block, unfolded.
  static func parseHeaderFields(_ headerText: String) -> [HeaderField] {
    var fields: [HeaderField] = []
    for line in lines(headerText) {
      if let last = fields.last, line.hasPrefix(" ") || line.hasPrefix("\t") {
        fields[fields.count - 1] = HeaderField(
          name: last.name, text: last.text + MimeEncoding.crlf + line,
          value: trimmed(last.value + " " + trimmed(line)))
      } else if let colon = line.firstIndex(of: ":"), colon != line.startIndex {
        fields.append(
          HeaderField(
            name: trimmed(line[..<colon]), text: line,
            value: trimmed(line[line.index(after: colon)...])))
      }
    }
    return fields
  }

  // the highest RFC 2231 section number read; a piece numbered higher is ignored.
  private static let maxParameterSection = 999

  // the `name=value` pairs of a Content-Type's parameter list, in order, quoted values unquoted and
  // plain ones trimmed; a stretch with no `=` is skipped. One pass, so a long value can't stall it.
  private static func contentTypeParameters(_ rest: String) -> [(String, String)] {
    let chars = Array(rest)
    func isSpace(_ at: Int) -> Bool { at < chars.count && chars[at].isWhitespace }
    var pairs: [(String, String)] = []
    var index = 0
    while index < chars.count {
      while isSpace(index) { index += 1 }
      let nameStart = index
      while index < chars.count && chars[index] != "=" && chars[index] != ";"
        && !chars[index].isWhitespace
      {
        index += 1
      }
      let name = String(chars[nameStart..<index])
      var equals = index
      while isSpace(equals) { equals += 1 }
      if name.isEmpty {
        index += 1
      } else if equals >= chars.count || chars[equals] != "=" {
        index = equals
      } else {
        var valueStart = equals + 1
        while isSpace(valueStart) { valueStart += 1 }
        var close: Int?
        if valueStart < chars.count && chars[valueStart] == "\"" {
          var at = valueStart + 1
          while at < chars.count && chars[at] != "\"" { at += chars[at] == "\\" ? 2 : 1 }
          if at < chars.count { close = at }
        }
        if let close {
          var unquoted = ""
          var at = valueStart + 1
          while at < close {
            if chars[at] == "\\" && at + 1 < close { at += 1 }
            unquoted.append(chars[at])
            at += 1
          }
          pairs.append((name, unquoted))
          index = close + 1
        } else {
          let end = chars[valueStart...].firstIndex(of: ";") ?? chars.count
          pairs.append((name, trimmed(String(chars[valueStart..<end]))))
          index = end
        }
      }
    }
    return pairs
  }

  /// a Content-Type value as type and parameters; quoted values unquoted, RFC 2231 `*` sections
  /// joined.
  public static func parseContentType(_ value: String?) -> ContentType {
    guard let value else { return ContentType(type: "text/plain", params: [:]) }
    let semicolon = value.firstIndex(of: ";")
    let type = trimmed(value[..<(semicolon ?? value.endIndex)]).lowercased()
    let rest = semicolon.map { index in String(value[value.index(after: index)...]) } ?? ""
    var params: [String: String] = [:]
    var continued: [String: [Int: String]] = [:]
    for (rawName, text) in contentTypeParameters(rest) {
      let name = rawName.lowercased()
      if let section = name.wholeMatch(of: /([^*]+)\*(\d+)\*?/) {
        guard let number = Int(section.output.2), number <= maxParameterSection else { continue }
        continued[String(section.output.1), default: [:]][number] = text
      } else {
        params[name.hasSuffix("*") ? String(name.dropLast()) : name] = text
      }
    }
    for (name, pieces) in continued {
      params[name] = pieces.keys.sorted().compactMap { key in pieces[key] }.joined()
    }
    return ContentType(type: type.isEmpty ? "text/plain" : type, params: params)
  }

  private static func hasPrefix(_ bytes: [UInt8], _ prefix: [UInt8], at index: Int, end: Int)
    -> Bool
  {
    index + prefix.count <= end && Array(bytes[index..<index + prefix.count]) == prefix
  }

  /// a multipart delimiter line (`(?:^|\r?\n)--boundary(--)?[ \t]*(?:\r?\n|$)`) starting at
  /// `index`: where it ends, and whether it closes the multipart.
  private static func delimiter(
    _ bytes: [UInt8], at index: Int, regionStart: Int, end: Int, dashBoundary: [UInt8]
  ) -> (end: Int, closes: Bool)? {
    var starts: [Int] = []
    if index == regionStart { starts.append(index) }
    if hasPrefix(bytes, [carriageReturn, lineFeed], at: index, end: end) {
      starts.append(index + 2)
    } else if index < end && bytes[index] == lineFeed {
      starts.append(index + 1)
    }
    for lineStart in starts where hasPrefix(bytes, dashBoundary, at: lineStart, end: end) {
      var cursor = lineStart + dashBoundary.count
      let closes = hasPrefix(bytes, Array("--".utf8), at: cursor, end: end)
      if closes { cursor += 2 }
      while cursor < end && (bytes[cursor] == UInt8(ascii: " ") || bytes[cursor] == 9) {
        cursor += 1
      }
      if hasPrefix(bytes, [carriageReturn, lineFeed], at: cursor, end: end) {
        return (cursor + 2, closes)
      } else if cursor < end && bytes[cursor] == lineFeed {
        return (cursor + 1, closes)
      } else if cursor == end {
        return (cursor, closes)
      }
    }
    return nil
  }

  /// the parts of the multipart body bytes[start..<end], each exactly as sent: the bytes after
  /// a delimiter line's line break up to (not including) the line break before the next
  /// delimiter (RFC 2046 §5.1.1).
  private static func multipartRanges(
    _ bytes: [UInt8], start: Int, end: Int, boundary: String
  ) -> [Range<Int>] {
    let dashBoundary = Array("--\(boundary)".utf8)
    var parts: [Range<Int>] = []
    var partStart: Int?
    var index = start
    while index <= end {
      guard
        let found = delimiter(
          bytes, at: index, regionStart: start, end: end, dashBoundary: dashBoundary)
      else {
        index += 1
        continue
      }
      if let partStart { parts.append(partStart..<index) }
      if found.closes { return parts }
      partStart = found.end
      index = max(found.end, index + 1)
    }
    if let partStart { parts.append(partStart..<end) }
    return parts
  }

  private static func parseMime(_ source: [UInt8], start: Int, end: Int, depth: Int)
    -> MimeEntity
  {
    let blank = blankLine(source, from: start, to: end)
    let leadingBreak =
      hasPrefix(source, [carriageReturn, lineFeed], at: start, end: end)
      ? 2 : start < end && source[start] == lineFeed ? 1 : 0
    let headerEnd: Int
    let bodyStart: Int
    if blank == nil && start < end
      && (source[start] == carriageReturn || source[start] == lineFeed)
    {
      (headerEnd, bodyStart) = (start, start + leadingBreak)
    } else if let blank {
      (headerEnd, bodyStart) =
        leadingBreak > 0 ? (start, start + leadingBreak) : (blank.lowerBound, blank.upperBound)
    } else {
      (headerEnd, bodyStart) = (end, end)
    }
    let headers = parseHeaderFields(bytesToBinary(source[start..<headerEnd])).map { field in
      MimeHeader(name: field.name, value: field.value)
    }
    let contentType = parseContentType(
      headers.first { field in field.name.lowercased() == "content-type" }?.value)
    var parts: [MimeEntity] = []
    if contentType.type.hasPrefix("multipart/"), let boundary = contentType.params["boundary"],
      !boundary.isEmpty, depth < maxDepth
    {
      parts = multipartRanges(source, start: bodyStart, end: end, boundary: boundary).map {
        range in
        parseMime(source, start: range.lowerBound, end: range.upperBound, depth: depth + 1)
      }
    }
    return MimeEntity(
      headers: headers, type: contentType.type, params: contentType.params, parts: parts,
      source: source, start: start, bodyStart: bodyStart, end: end)
  }

  /// parse a message or part into a tree.
  public static func parseMime(_ raw: [UInt8]) -> MimeEntity {
    parseMime(raw, start: 0, end: raw.count, depth: 0)
  }

  private static func hexValue(_ byte: UInt8) -> UInt8? {
    switch byte {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
    default: nil
    }
  }

  /// `=XX` escapes decoded; any other byte kept.
  private static func unescapeHex(_ bytes: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    var index = 0
    while index < bytes.count {
      if bytes[index] == UInt8(ascii: "="), index + 2 < bytes.count,
        let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2])
      {
        out.append(high << 4 | low)
        index += 3
      } else {
        out.append(bytes[index])
        index += 1
      }
    }
    return out
  }

  private static func quotedPrintable(_ bytes: [UInt8]) -> [UInt8] {
    var joined: [UInt8] = []
    var index = 0
    while index < bytes.count {
      if bytes[index] == UInt8(ascii: "=") {
        if hasPrefix(bytes, [carriageReturn, lineFeed], at: index + 1, end: bytes.count) {
          index += 3
          continue
        } else if index + 1 < bytes.count && bytes[index + 1] == lineFeed {
          index += 2
          continue
        }
      }
      joined.append(bytes[index])
      index += 1
    }
    return unescapeHex(joined)
  }

  /// a part's body with its Content-Transfer-Encoding undone, as bytes.
  public static func decodedBody(_ entity: MimeEntity) -> [UInt8] {
    switch entity.header("Content-Transfer-Encoding").map(trimmed)?.lowercased() {
    case "base64": lenientBase64(bytesToBinary(entity.rawBody))
    case "quoted-printable": quotedPrintable(entity.rawBody)
    default: entity.rawBody
    }
  }

  /// a text part's body as a string, transfer encoding and charset undone.
  public static func decodedText(_ entity: MimeEntity) -> String {
    Mime.decodeText(decodedBody(entity), charset: entity.params["charset"] ?? "utf-8")
  }

  /// decode RFC 2047 encoded words (`=?charset?B|Q?…?=`) in a header value; malformed ones stay
  /// as written.
  public static func decodeHeaderValue(_ value: String) -> String {
    let joined = value.replacing(/(=\?[^?]+\?[BbQq]\?[^?]*\?=)\s+(?==\?)/) { match in
      match.output.1
    }
    return joined.replacing(/=\?([^?*]+)(?:\*[^?]*)?\?([BbQq])\?([^?]*)\?=/) { match in
      let (whole, charset, encoding, text) = match.output
      let bytes: [UInt8]? =
        encoding.uppercased() == "B"
        ? atobBytes(String(text))
        : binaryToBytes(String(text).replacingOccurrences(of: "_", with: " ")).map(unescapeHex)
      return bytes.map { decoded in Mime.decodeText(decoded, charset: String(charset)) }
        ?? String(whole)
    }
  }

  /// every entity in the tree, depth first, the root first.
  public static func walk(_ entity: MimeEntity) -> [MimeEntity] {
    [entity] + entity.parts.flatMap(walk)
  }
}
