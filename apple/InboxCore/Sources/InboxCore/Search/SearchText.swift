import Foundation

/// string work on UTF-16 offsets, as the shared TypeScript does it (`slice`, `indexOf`, `\s`).
enum SearchText {
  static let quote: UInt16 = 0x22
  static let hash: UInt16 = 0x23
  static let minus: UInt16 = 0x2D
  static let colon: UInt16 = 0x3A
  static let slash: UInt16 = 0x2F

  /// a string's UTF-16 units.
  static func units(_ text: String) -> [UInt16] {
    Array(text.utf16)
  }

  /// a string's length in UTF-16 units, as JavaScript's `length`.
  static func length(_ text: String) -> Int {
    text.utf16.count
  }

  /// units `start` up to `end` as text, clamped as JavaScript's `slice` does (no negative offsets).
  static func slice(_ units: [UInt16], _ start: Int, _ end: Int? = nil) -> String {
    let lower = min(max(start, 0), units.count)
    let upper = min(max(end ?? units.count, lower), units.count)
    return JavaScriptText.string(units[lower..<upper])
  }

  /// `text.slice(start, end)` by UTF-16 offsets.
  static func slice(_ text: String, _ start: Int, _ end: Int? = nil) -> String {
    slice(units(text), start, end)
  }

  /// the first offset at or after `from` holding `unit`, or -1.
  static func indexOf(_ units: [UInt16], _ unit: UInt16, from: Int = 0) -> Int {
    var index = max(from, 0)
    while index < units.count {
      if units[index] == unit { return index }
      index += 1
    }
    return -1
  }

  /// the last offset at or before `from` holding `unit`, or -1, as `lastIndexOf`.
  static func lastIndexOf(_ units: [UInt16], _ unit: UInt16, from: Int) -> Int {
    var index = min(from, units.count - 1)
    while index >= 0 {
      if units[index] == unit { return index }
      index -= 1
    }
    return -1
  }

  /// whether a UTF-16 unit is in JavaScript's `\s`.
  static func isSpace(_ unit: UInt16) -> Bool {
    JavaScriptText.isWhitespace(UInt32(unit))
  }

  /// whether `haystack` holds `needle`, comparing UTF-16 units as `includes` does.
  static func includes(_ haystack: String, _ needle: String) -> Bool {
    let hay = units(haystack)
    let wanted = units(needle)
    if wanted.isEmpty { return true }
    if wanted.count > hay.count {
      return false
    } else {
      for start in 0...(hay.count - wanted.count)
      where hay[start] == wanted[0] && hay[start..<(start + wanted.count)].elementsEqual(wanted) {
        return true
      }
      return false
    }
  }

  /// text with JavaScript's `trimStart()` applied.
  static func trimStart(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let first = scalars.firstIndex(where: { scalar in !JavaScriptText.isWhitespace(scalar) })
    else { return "" }
    return String(scalars[first...])
  }

  /// text with JavaScript's `trimEnd()` applied.
  static func trimEnd(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let last = scalars.lastIndex(where: { scalar in !JavaScriptText.isWhitespace(scalar) })
    else { return "" }
    return String(scalars[...last])
  }

  /// text split at each run of scalars `isSeparator` accepts, as `split(/[…]+/)`: empty parts kept.
  static func split(_ text: String, where isSeparator: (Unicode.Scalar) -> Bool) -> [String] {
    var parts: [String] = []
    var current = String.UnicodeScalarView()
    var inRun = false
    for scalar in text.unicodeScalars {
      if isSeparator(scalar) {
        if !inRun {
          parts.append(String(current))
          current = String.UnicodeScalarView()
        }
        inRun = true
      } else {
        current.append(scalar)
        inRun = false
      }
    }
    parts.append(String(current))
    return parts
  }

  /// each run of scalars `matches` accepts replaced by `replacement`, as `replace(/[…]+/g, …)`.
  static func replaceRuns(
    _ text: String, with replacement: String, where matches: (Unicode.Scalar) -> Bool
  ) -> String {
    var result = String.UnicodeScalarView()
    var inRun = false
    for scalar in text.unicodeScalars {
      if matches(scalar) {
        if !inRun { result.append(contentsOf: replacement.unicodeScalars) }
        inRun = true
      } else {
        result.append(scalar)
        inRun = false
      }
    }
    return String(result)
  }

  /// whether a UTF-16 unit is an ASCII letter or `_`, as `[A-Za-z_]`.
  static func isNameUnit(_ unit: UInt16) -> Bool {
    (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit) || unit == 0x5F
  }

  /// whether a UTF-16 unit is an ASCII word character, as JavaScript's `\w`.
  static func isWordUnit(_ unit: UInt16) -> Bool {
    isNameUnit(unit) || (0x30...0x39).contains(unit)
  }

  /// split `name:value` as `/^([A-Za-z_]+):(.+)$/s` does; nil when it isn't one.
  static func operatorTerm(_ units: [UInt16]) -> (name: String, value: String)? {
    var index = 0
    while index < units.count, isNameUnit(units[index]) { index += 1 }
    if index > 0, index < units.count, units[index] == colon, index + 1 < units.count {
      return (slice(units, 0, index), slice(units, index + 1))
    } else {
      return nil
    }
  }

  /// items sorted by `areInIncreasingOrder`, keeping equal items in their order, as `Array.sort`.
  static func stableSorted<Item>(
    _ items: [Item], by areInIncreasingOrder: (Item, Item) -> Bool
  ) -> [Item] {
    items.enumerated()
      .sorted { left, right in
        if areInIncreasingOrder(left.element, right.element) {
          return true
        } else if areInIncreasingOrder(right.element, left.element) {
          return false
        } else {
          return left.offset < right.offset
        }
      }
      .map { pair in pair.element }
  }
}
