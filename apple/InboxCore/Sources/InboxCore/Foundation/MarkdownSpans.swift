import Foundation

/// what a styled stretch of the composer's text is, in tie-break order when two spans cover the
/// same range.
public enum MarkdownSpanKind: String, Sendable, Hashable, Codable, CaseIterable {
  /// an inline image, `![alt](cid:id)`.
  case image
  /// a bare URL.
  case url
  /// `*bold*`, markers included.
  case bold
  /// `_italic_`, markers included.
  case italic
  /// one marker of a bold or italic span.
  case marker
}

/// a styled stretch of the text, from `start` up to (not including) `end`, in UTF-16 units.
public struct MarkdownSpan: Sendable, Hashable {
  /// where it starts, in UTF-16 units.
  public let start: Int
  /// where it ends (exclusive), in UTF-16 units.
  public let end: Int
  /// what it is.
  public let kind: MarkdownSpanKind

  /// make a span from its range and kind.
  public init(start: Int, end: Int, kind: MarkdownSpanKind) {
    self.start = start
    self.end = end
    self.kind = kind
  }
}

/// what the composer's text means: latr's `*bold*` and `_italic_`, plus bare URLs and inline
/// images (`![alt](cid:id)`), which the styles never reach into
/// (`shared/src/compose/markdown-spans.ts`).
public enum MarkdownSpans {
  /// span kinds in their tie-break order when two spans cover the same range.
  public static let markdownSpanKinds = MarkdownSpanKind.allCases

  /// the spans of the composer's text.
  ///
  /// each `*bold*`/`_italic_` (markers included) with a `marker` span for each of its two markers,
  /// by latr's rules; each bare URL; each inline image. Images and URLs are read first and count as
  /// letters to the style rules, so no marker inside one opens or closes a style. Sorted by start,
  /// then end descending, then kind in ``markdownSpanKinds`` order.
  public static func markdownSpans(_ text: String) -> [MarkdownSpan] {
    let units = Array(text.utf16)
    var spans = literalSpans(text, units)
    var masked = units
    let letter = UInt16(UInt8(ascii: "a"))
    for span in spans {
      masked.replaceSubrange(
        span.start..<span.end, with: repeatElement(letter, count: span.end - span.start))
    }
    for style in InlineStyles.parse(masked) {
      let kind: MarkdownSpanKind = style.style == .bold ? .bold : .italic
      spans.append(MarkdownSpan(start: style.start, end: style.end, kind: kind))
      spans.append(MarkdownSpan(start: style.start, end: style.start + 1, kind: .marker))
      spans.append(MarkdownSpan(start: style.end - 1, end: style.end, kind: .marker))
    }
    let order = Dictionary(
      uniqueKeysWithValues: markdownSpanKinds.enumerated().map { index, kind in (kind, index) })
    return spans.sorted { left, right in
      if left.start != right.start {
        left.start < right.start
      } else if left.end != right.end {
        left.end > right.end
      } else {
        order[left.kind, default: 0] < order[right.kind, default: 0]
      }
    }
  }

  // inline images and bare URLs, in order; they never overlap.
  private static func literalSpans(_ text: String, _ units: [UInt16]) -> [MarkdownSpan] {
    var spans: [MarkdownSpan] = []
    let links = Dictionary(
      WebLinks.findWebLinks(text).map { link in (link.start, link) },
      uniquingKeysWith: { first, _ in first })
    var index = 0
    while index < units.count {
      if let end = imageEnd(units, index) {
        spans.append(MarkdownSpan(start: index, end: end, kind: .image))
        index = end
      } else if let link = links[index] {
        spans.append(MarkdownSpan(start: index, end: link.end, kind: .url))
        index = link.end
      } else {
        index += 1
      }
    }
    return spans
  }

  // the end of `^!\[[^\]\n]*\]\(cid:[^\s()]+\)` (any case) at `index`, or nil.
  private static func imageEnd(_ units: [UInt16], _ index: Int) -> Int? {
    func unit(_ character: Unicode.Scalar) -> UInt16 { UInt16(character.value) }
    guard index + 1 < units.count, units[index] == unit("!"), units[index + 1] == unit("[")
    else { return nil }
    var position = index + 2
    while position < units.count, units[position] != unit("]"), units[position] != unit("\n") {
      position += 1
    }
    guard position + 1 < units.count, units[position] == unit("]"),
      units[position + 1] == unit("(")
    else { return nil }
    position += 2
    let scheme = units[position...].prefix(4).map { value in
      (0x41...0x5A).contains(value) ? value | 0x20 : value
    }
    guard scheme == Array("cid:".utf16) else { return nil }
    position += 4
    let sourceStart = position
    while position < units.count, units[position] != unit("("), units[position] != unit(")"),
      !JavaScriptText.isWhitespace(UInt32(units[position]))
    {
      position += 1
    }
    if position > sourceStart, position < units.count, units[position] == unit(")") {
      return position + 1
    } else {
      return nil
    }
  }
}
