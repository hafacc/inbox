import Foundation

/// byte-level encodings for building MIME messages: UTF-8, base64, quoted-printable, RFC 2047
/// encoded words and header folding (`shared/src/compose/encoding.ts`).
public enum MimeEncoding {
  /// line break used throughout a built message.
  public static let crlf = "\r\n"

  /// longest line, without its CRLF, a base64 or quoted-printable body produces.
  public static let maxBodyLine = 76

  /// folded header lines are kept to this length where a break point allows.
  public static let maxHeaderLine = 78

  // 45 bytes is 60 base64 characters, 72 with `=?UTF-8?B?` and `?=`.
  private static let encodedWordBytes = 45

  /// encode a string as UTF-8 bytes.
  public static func utf8(_ text: String) -> [UInt8] {
    Array(text.utf8)
  }

  /// count the bytes a code point takes in UTF-8.
  public static func utf8Length(_ codePoint: UInt32) -> Int {
    if codePoint < 0x80 {
      1
    } else if codePoint < 0x800 {
      2
    } else if codePoint < 0x10000 {
      3
    } else {
      4
    }
  }

  /// whether every character is printable ASCII (space through `~`).
  public static func isPrintableAscii(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { scalar in (0x20...0x7E).contains(scalar.value) }
  }

  /// encode bytes as standard base64 (with `=` padding) on one line.
  public static func base64(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString()
  }

  /// encode bytes as base64 in lines of 76 characters joined by CRLF, with no trailing break.
  public static func base64Lines(_ bytes: [UInt8]) -> String {
    let encoded = Array(base64(bytes))
    return stride(from: 0, to: encoded.count, by: maxBodyLine)
      .map { start in String(encoded[start..<min(start + maxBodyLine, encoded.count)]) }
      .joined(separator: crlf)
  }

  /// turn line breaks of any kind (CRLF, CR, LF) into LF.
  public static func normalizeNewlines(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    var afterCarriageReturn = false
    for scalar in text.unicodeScalars {
      if scalar == "\r" {
        scalars.append("\n")
        afterCarriageReturn = true
      } else {
        if !(afterCarriageReturn && scalar == "\n") { scalars.append(scalar) }
        afterCarriageReturn = false
      }
    }
    return String(scalars)
  }

  private static func hexByte(_ byte: UInt8) -> String {
    "=" + String(format: "%02X", byte)
  }

  /// encode text as quoted-printable (RFC 2045) UTF-8, lines joined by CRLF with no trailing break.
  ///
  /// Bytes 33–60 and 62–126 stay as they are; space and tab stay unless they end a line;
  /// everything else is `=XX` in upper-case hex. An encoded line holds at most 75 characters
  /// before a soft break (`=` CRLF), and an escape is never split.
  public static func quotedPrintable(_ text: String) -> String {
    var out: [String] = []
    for line in normalizeNewlines(text).components(separatedBy: "\n") {
      let bytes = utf8(line)
      var current = ""
      for (index, byte) in bytes.enumerated() {
        let last = index == bytes.count - 1
        let token: String
        if (byte == 0x20 || byte == 0x09) && !last {
          token = String(UnicodeScalar(byte))
        } else if byte >= 33 && byte <= 126 && byte != 61 {
          token = String(UnicodeScalar(byte))
        } else {
          token = hexByte(byte)
        }
        if current.utf8.count + token.utf8.count > maxBodyLine - 1 {
          out.append(current + "=")
          current = ""
        }
        current += token
      }
      out.append(current)
    }
    return out.joined(separator: crlf)
  }

  /// RFC 2047 encoded words (`=?UTF-8?B?…?=`) for text, each holding at most 45 bytes of UTF-8 and
  /// never splitting a character, so each word is at most 72 characters long.
  public static func encodedWords(_ text: String) -> [String] {
    var words: [String] = []
    var chunk = String.UnicodeScalarView()
    var chunkBytes = 0
    for scalar in text.unicodeScalars {
      let size = utf8Length(scalar.value)
      if chunkBytes + size > encodedWordBytes {
        words.append("=?UTF-8?B?\(base64(utf8(String(chunk))))?=")
        chunk = String.UnicodeScalarView()
        chunkBytes = 0
      }
      chunk.append(scalar)
      chunkBytes += size
    }
    if !chunk.isEmpty || words.isEmpty {
      words.append("=?UTF-8?B?\(base64(utf8(String(chunk))))?=")
    }
    return words
  }

  /// unstructured header text (such as a subject) as it goes on the wire: unchanged when it is
  /// printable ASCII without `=?`, otherwise the whole text as encoded words separated by spaces.
  public static func encodeHeaderText(_ text: String) -> String {
    if isPrintableAscii(text) && !text.contains("=?") {
      text
    } else {
      encodedWords(text).joined(separator: " ")
    }
  }

  /// build a header line `Name: value`, folded (CRLF and a space) at spaces so lines stay within 78
  /// characters where possible.
  ///
  /// A word longer than a line is never split.
  public static func foldHeader(_ name: String, _ value: String) -> String {
    var lines: [String] = []
    var current = "\(name):"
    var lineHasWord = false
    for word in value.components(separatedBy: " ") {
      if lineHasWord && current.utf16.count + 1 + word.utf16.count > maxHeaderLine {
        lines.append(current)
        current = " \(word)"
      } else {
        current += " \(word)"
        lineHasWord = true
      }
    }
    lines.append(current)
    return lines.joined(separator: crlf)
  }

  /// encode bytes as URL-safe base64 without padding, as Gmail's `raw` fields take it.
  public static func base64Url(_ bytes: [UInt8]) -> String {
    base64(bytes)
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  /// encode a built message as Gmail's `message.raw`: base64url of its UTF-8 bytes.
  public static func gmailRaw(_ message: String) -> String {
    base64Url(utf8(message))
  }

  /// make a fresh random token for a message boundary: 24 hex digits from a secure random source.
  public static func randomBoundary() -> String {
    var generator = SystemRandomNumberGenerator()
    let bytes = (0..<12).map { _ in UInt8.random(in: 0...255, using: &generator) }
    return bytes.map { byte in String(format: "%02x", byte) }.joined()
  }
}
