import Foundation

/// text rules as JavaScript applies them, so ports of the shared TypeScript match it: `\s`,
/// `trim()`, Unicode property classes and UTF-16 offsets.
enum JavaScriptText {
  /// whether a code point is in JavaScript's `\s` (with or without the `u` flag).
  static func isWhitespace(_ value: UInt32) -> Bool {
    switch value {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F,
      0x3000, 0xFEFF:
      true
    default: false
    }
  }

  /// whether a scalar is in JavaScript's `\s`.
  static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
    isWhitespace(scalar.value)
  }

  /// text with JavaScript's `trim()` applied: `\s` removed from both ends.
  static func trim(_ text: String) -> String {
    let scalars = text.unicodeScalars
    if let first = scalars.firstIndex(where: { scalar in !isWhitespace(scalar) }) {
      let last = scalars.lastIndex(where: { scalar in !isWhitespace(scalar) }) ?? first
      return String(scalars[first...last])
    } else {
      return ""
    }
  }

  /// text with JavaScript's `trimStart()` applied.
  static func trimStart(_ text: String) -> String {
    let scalars = text.unicodeScalars
    if let first = scalars.firstIndex(where: { scalar in !isWhitespace(scalar) }) {
      return String(scalars[first...])
    } else {
      return ""
    }
  }

  /// text with JavaScript's `trimEnd()` applied.
  static func trimEnd(_ text: String) -> String {
    let scalars = text.unicodeScalars
    if let last = scalars.lastIndex(where: { scalar in !isWhitespace(scalar) }) {
      return String(scalars[...last])
    } else {
      return ""
    }
  }

  /// whether a code point is a letter (`\p{L}`).
  static func isLetter(_ value: UInt32) -> Bool {
    guard let scalar = Unicode.Scalar(value) else { return false }
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
      return true
    default: return false
    }
  }

  /// whether a code point is a number (`\p{N}`).
  static func isNumber(_ value: UInt32) -> Bool {
    guard let scalar = Unicode.Scalar(value) else { return false }
    switch scalar.properties.generalCategory {
    case .decimalNumber, .letterNumber, .otherNumber: return true
    default: return false
    }
  }

  /// whether a code point is a decimal digit (`\p{Nd}`).
  static func isDecimalDigit(_ value: UInt32) -> Bool {
    Unicode.Scalar(value)?.properties.generalCategory == .decimalNumber
  }

  /// whether a code point is a mark (`\p{M}`).
  static func isMark(_ value: UInt32) -> Bool {
    guard let scalar = Unicode.Scalar(value) else { return false }
    switch scalar.properties.generalCategory {
    case .nonspacingMark, .spacingMark, .enclosingMark: return true
    default: return false
    }
  }

  /// whether a code point is a letter or a number (`[\p{L}\p{N}]`).
  static func isLetterOrNumber(_ value: UInt32) -> Bool {
    isLetter(value) || isNumber(value)
  }

  /// whether a UTF-16 unit is half of a surrogate pair.
  static func isSurrogate(_ unit: UInt16) -> Bool {
    (0xD800...0xDFFF).contains(unit)
  }

  /// the code point starting at a UTF-16 offset, as `String.prototype.codePointAt` gives it.
  static func codePoint(at index: Int, in units: [UInt16]) -> UInt32? {
    guard index >= 0, index < units.count else { return nil }
    let unit = units[index]
    if (0xD800...0xDBFF).contains(unit), index + 1 < units.count,
      (0xDC00...0xDFFF).contains(units[index + 1])
    {
      return 0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(units[index + 1]) - 0xDC00)
    } else {
      return UInt32(unit)
    }
  }

  /// the code point ending just before a UTF-16 offset.
  static func codePoint(before index: Int, in units: [UInt16]) -> UInt32? {
    guard index > 0, index <= units.count else { return nil }
    let low = units[index - 1]
    if (0xDC00...0xDFFF).contains(low), index >= 2, (0xD800...0xDBFF).contains(units[index - 2]) {
      return codePoint(at: index - 2, in: units)
    } else {
      return UInt32(low)
    }
  }

  /// whether a single UTF-16 unit, tested alone as a `u`-flag regex does, is a letter or number.
  static func unitIsLetterOrNumber(_ unit: UInt16) -> Bool {
    !isSurrogate(unit) && isLetterOrNumber(UInt32(unit))
  }

  /// UTF-16 units as a string.
  static func string(_ units: some Collection<UInt16>) -> String {
    String(decoding: units, as: UTF16.self)
  }

  /// a string's first `count` UTF-16 units, as `slice(0, count)`.
  static func prefix(_ text: String, units count: Int) -> String {
    string(text.utf16.prefix(count))
  }

  /// whether `text` starts with `prefix`, comparing UTF-16 units as `startsWith` does.
  static func startsWith(_ text: String, _ prefix: String) -> Bool {
    text.utf16.starts(with: prefix.utf16)
  }

  /// whether `text` ends with `suffix`, comparing UTF-16 units as `endsWith` does.
  static func endsWith(_ text: String, _ suffix: String) -> Bool {
    text.utf16.reversed().starts(with: suffix.utf16.reversed())
  }

  /// whether `left` sorts before `right` by UTF-16 units, as JavaScript's `<` on strings.
  static func precedes(_ left: String, _ right: String) -> Bool {
    left.utf16.lexicographicallyPrecedes(right.utf16)
  }

  /// `-1`, `0` or `1` as `left` sorts before, with or after `right` by UTF-16 units.
  static func compare(_ left: String, _ right: String) -> Int {
    if precedes(left, right) {
      -1
    } else {
      precedes(right, left) ? 1 : 0
    }
  }

  /// runs of `\s` turned into one space.
  static func collapseWhitespace(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    var inRun = false
    for scalar in text.unicodeScalars {
      if isWhitespace(scalar) {
        if !inRun { scalars.append(" ") }
        inRun = true
      } else {
        scalars.append(scalar)
        inRun = false
      }
    }
    return String(scalars)
  }
}
