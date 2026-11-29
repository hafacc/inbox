import Foundation

/// a text style latr's markers give.
public enum InlineStyle: String, Sendable, Hashable, Codable {
  /// `*bold*`.
  case bold
  /// `_italic_`.
  case italic
}

/// a styled stretch: `start` and `end` are UTF-16 offsets covering both markers, `text[start]`
/// and `text[end - 1]`.
public struct StyleSpan: Sendable, Hashable {
  /// the style.
  public let style: InlineStyle
  /// where the opening marker is, in UTF-16 units.
  public let start: Int
  /// just past the closing marker, in UTF-16 units.
  public let end: Int

  /// make a span from its style and range.
  public init(style: InlineStyle, start: Int, end: Int) {
    self.style = style
    self.start = start
    self.end = end
  }
}

/// a replacement of `[from, to)` with `insert`, and the selection to restore afterward, in
/// UTF-16 units.
public struct WrapEdit: Sendable, Hashable {
  /// where the replaced range starts.
  public let from: Int
  /// where the replaced range ends (exclusive).
  public let to: Int
  /// the text put in its place.
  public let insert: String
  /// where the selection starts afterward.
  public let selStart: Int
  /// where the selection ends afterward.
  public let selEnd: Int

  /// make an edit from its replaced range, its text and the selection after it.
  public init(from: Int, to: Int, insert: String, selStart: Int, selEnd: Int) {
    self.from = from
    self.to = to
    self.insert = insert
    self.selStart = selStart
    self.selEnd = selEnd
  }
}

/// latr's text styles, `*bold*` and `_italic_` (`shared/src/compose/inline-style.ts`).
public enum InlineStyles {
  private static let asterisk = UInt16(UInt8(ascii: "*"))
  private static let underscore = UInt16(UInt8(ascii: "_"))
  private static let newline = UInt16(UInt8(ascii: "\n"))

  // letters, decimal digits and combining marks count as word characters.
  private static func isWordCharacter(_ codePoint: UInt32) -> Bool {
    JavaScriptText.isLetter(codePoint) || JavaScriptText.isDecimalDigit(codePoint)
      || JavaScriptText.isMark(codePoint)
  }

  /// find the `*bold*` and `_italic_` spans; markers stay in the text, so offsets are its own.
  public static func parseInlineStyles(_ text: String) -> [StyleSpan] {
    parse(Array(text.utf16))
  }

  static func parse(_ units: [UInt16]) -> [StyleSpan] {
    guard units.contains(asterisk) || units.contains(underscore) else { return [] }
    var spans: [StyleSpan] = []
    var stack: [Int] = []
    // per-marker indices into `stack`; an entry is live only while `stack[slot]` still holds its
    // position.
    var open: [UInt16: [(slot: Int, position: Int)]] = [asterisk: [], underscore: []]
    for (index, unit) in units.enumerated() {
      if unit == newline {
        stack.removeAll()
        open[asterisk] = []
        open[underscore] = []
        continue
      }
      guard unit == asterisk || unit == underscore else { continue }
      let previous = JavaScriptText.codePoint(before: index, in: units)
      let next = index + 1 < units.count ? JavaScriptText.codePoint(at: index + 1, in: units) : nil
      if previous == UInt32(unit) || next == UInt32(unit) { continue }
      let canClose =
        (previous.map { value in !JavaScriptText.isWhitespace(value) } ?? false)
        && (next.map { value in !isWordCharacter(value) } ?? true)
      let canOpen =
        (next.map { value in !JavaScriptText.isWhitespace(value) } ?? false)
        && (previous.map { value in !isWordCharacter(value) } ?? true)
      var opener: (slot: Int, position: Int)?
      if canClose {
        while let top = open[unit]?.last {
          if top.slot < stack.count && stack[top.slot] == top.position {
            opener = top
            break
          }
          open[unit]?.removeLast()
        }
      }
      if let opener {
        spans.append(
          StyleSpan(
            style: unit == asterisk ? .bold : .italic, start: opener.position, end: index + 1))
        open[unit]?.removeLast()
        stack.removeSubrange(opener.slot...)
      } else if canOpen {
        open[unit]?.append((slot: stack.count, position: index))
        stack.append(index)
      }
    }
    return spans.sorted { left, right in
      left.start != right.start ? left.start < right.start : left.end > right.end
    }
  }

  /// the text with every span's markers removed.
  public static func plainText(_ text: String) -> String {
    let units = Array(text.utf16)
    let spans = parse(units)
    guard !spans.isEmpty else { return text }
    var markers = Set<Int>()
    for span in spans {
      markers.insert(span.start)
      markers.insert(span.end - 1)
    }
    return JavaScriptText.string(
      units.enumerated().filter { index, _ in !markers.contains(index) }.map { _, unit in unit })
  }

  /// what Bold or Italic replaces `[start, end)` with, and the selection to restore afterward.
  ///
  /// Toggles: a selection already wrapped in `marker` (just outside it, or as its own first and
  /// last characters) is unwrapped.
  public static func wrapSelection(_ value: String, start: Int, end: Int, marker: Character)
    -> WrapEdit
  {
    let units = Array(value.utf16)
    let markerUnit = marker.utf16.first ?? asterisk
    var start = start
    var end = end
    while start < end, start < units.count, isWhitespaceUnit(units[start]) { start += 1 }
    while end > start, end - 1 < units.count, isWhitespaceUnit(units[end - 1]) { end -= 1 }
    let inner = Array(units[start..<end])
    let markerText = String(marker)
    if start > 0, start - 1 < units.count, units[start - 1] == markerUnit, end < units.count,
      units[end] == markerUnit
    {
      return WrapEdit(
        from: start - 1, to: end + 1, insert: JavaScriptText.string(inner), selStart: start - 1,
        selEnd: end - 1)
    } else if inner.count >= 2, inner.first == markerUnit, inner.last == markerUnit {
      return WrapEdit(
        from: start, to: end, insert: JavaScriptText.string(inner.dropFirst().dropLast()),
        selStart: start, selEnd: end - 2)
    } else {
      return WrapEdit(
        from: start, to: end, insert: markerText + JavaScriptText.string(inner) + markerText,
        selStart: start + 1, selEnd: end + 1)
    }
  }

  private static func isWhitespaceUnit(_ unit: UInt16) -> Bool {
    !JavaScriptText.isSurrogate(unit) && JavaScriptText.isWhitespace(UInt32(unit))
  }
}
