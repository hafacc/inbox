import Foundation

/// small text and date helpers used across the shared rules (`shared/src/format.ts`).
public enum Format {
  /// english month abbreviations, January first.
  public static let monthAbbreviations = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ]

  /// locale for day and month names, which always sit inside English text.
  public static let labelLocale = "en-US"

  /// turn a whole number into decimal, zero-padded to `width` digits.
  public static func zeroPad(_ value: Int, width: Int = 2) -> String {
    let digits = String(value)
    let missing = width - digits.utf16.count
    return missing > 0 ? String(repeating: "0", count: missing) + digits : digits
  }

  /// escape text for HTML content and double-quoted attributes.
  public static func escapeHtml(_ text: String) -> String {
    var escaped = ""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "&": escaped += "&amp;"
      case "<": escaped += "&lt;"
      case ">": escaped += "&gt;"
      case "\"": escaped += "&quot;"
      default: escaped.unicodeScalars.append(scalar)
      }
    }
    return escaped
  }

  /// give text LF line breaks, with trailing spaces and tabs on each line and leading and trailing
  /// blank lines removed.
  public static func trimLines(_ text: String) -> String {
    let lines = MimeEncoding.normalizeNewlines(text).unicodeScalars
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line in
        var scalars = Array(line)
        while let last = scalars.last, last == " " || last == "\t" { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
      }
    var scalars = Array(lines.joined(separator: "\n").unicodeScalars)
    while scalars.first == "\n" { scalars.removeFirst() }
    while scalars.last == "\n" { scalars.removeLast() }
    return String(String.UnicodeScalarView(scalars))
  }
}
