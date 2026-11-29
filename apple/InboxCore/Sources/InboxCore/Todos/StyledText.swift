import Foundation

/// a piece of a todo's text as shown: plain text, a style marker, a `#tag`, a web address, or a
/// styled span.
public enum StyledNode: Sendable, Hashable, Codable {
  /// plain text.
  case text(String)
  /// a style marker, shown dimmed.
  case marker(String)
  /// a `#tag`, shown as a chip.
  case tag(String)
  /// a web address and where it leads.
  case link(text: String, href: String)
  /// a styled span: its markers and what they hold.
  indirect case span(style: InlineStyle, children: [StyledNode])

  private enum CodingKeys: String, CodingKey {
    case kind, text, href, style, children
  }

  /// decode a node from `{kind, ...}`.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "text": self = .text(try container.decode(String.self, forKey: .text))
    case "marker": self = .marker(try container.decode(String.self, forKey: .text))
    case "tag": self = .tag(try container.decode(String.self, forKey: .text))
    case "link":
      self = .link(
        text: try container.decode(String.self, forKey: .text),
        href: try container.decode(String.self, forKey: .href))
    case "span":
      self = .span(
        style: try container.decode(InlineStyle.self, forKey: .style),
        children: try container.decode([StyledNode].self, forKey: .children))
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: container, debugDescription: "unknown kind \(kind)")
    }
  }

  /// encode a node as `{kind, ...}`.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .text(let text):
      try container.encode("text", forKey: .kind)
      try container.encode(text, forKey: .text)
    case .marker(let text):
      try container.encode("marker", forKey: .kind)
      try container.encode(text, forKey: .text)
    case .tag(let text):
      try container.encode("tag", forKey: .kind)
      try container.encode(text, forKey: .text)
    case .link(let text, let href):
      try container.encode("link", forKey: .kind)
      try container.encode(text, forKey: .text)
      try container.encode(href, forKey: .href)
    case .span(let style, let children):
      try container.encode("span", forKey: .kind)
      try container.encode(style, forKey: .style)
      try container.encode(children, forKey: .children)
    }
  }
}

/// latr's styled text tree (`shared/src/todos/styled.ts`), for showing a todo with its markers
/// dimmed, its `#tags` as chips and its web addresses as links.
public enum StyledText {
  private struct Leaf {
    let start: Int
    let end: Int
    let href: String?
  }

  /// the (properly nested) styled spans as a tree, with markers, `#tags` and web addresses as
  /// their own leaves.
  ///
  /// Web addresses are found first and count as letters to the style and tag rules, so no marker
  /// or `#` inside one styles it.
  public static func styledTree(_ text: String) -> [StyledNode] {
    let units = Array(text.utf16)
    let links = WebLinks.findWebLinks(text)
    var maskedUnits = units
    let letter = UInt16(UInt8(ascii: "a"))
    for link in links {
      for index in link.start..<link.end { maskedUnits[index] = letter }
    }
    let masked = JavaScriptText.string(maskedUnits)
    let spans = InlineStyles.parseInlineStyles(masked)
    let leaves = SearchText.stableSorted(
      Tags.parseTags(masked).map { tag in Leaf(start: tag.start, end: tag.end, href: nil) }
        + links.map { link in Leaf(start: link.start, end: link.end, href: link.href) }
    ) { first, second in first.start < second.start }
    var next = 0

    // pushes text[from, to), cutting out the parts of tags and links inside it.
    func pushText(_ nodes: inout [StyledNode], _ from: Int, _ to: Int) {
      var position = from
      for leaf in leaves {
        let start = max(leaf.start, position)
        let end = min(leaf.end, to)
        if start >= end { continue }
        if start > position {
          nodes.append(.text(SearchText.slice(units, position, start)))
        }
        let piece = SearchText.slice(units, start, end)
        if let href = leaf.href {
          nodes.append(.link(text: piece, href: href))
        } else {
          nodes.append(.tag(piece))
        }
        position = end
      }
      if position < to { nodes.append(.text(SearchText.slice(units, position, to))) }
    }

    func build(_ limit: Int, _ from: Int) -> [StyledNode] {
      var nodes: [StyledNode] = []
      var position = from
      while position < limit {
        if next < spans.count && spans[next].start < limit {
          let span = spans[next]
          if span.start > position { pushText(&nodes, position, span.start) }
          next += 1
          let inner = build(span.end - 1, span.start + 1)
          nodes.append(
            .span(
              style: span.style,
              children: [.marker(SearchText.slice(units, span.start, span.start + 1))] + inner
                + [.marker(SearchText.slice(units, span.end - 1, span.end))]))
          position = span.end
        } else {
          pushText(&nodes, position, limit)
          position = limit
        }
      }
      return nodes
    }

    return build(units.count, 0)
  }

  /// a todo's text as a one-line summary shows it, in pieces: its style markers dropped, its web
  /// addresses kept as text, its tags their own pieces, neighboring text joined, the whole trimmed.
  public static func plainPieces(_ text: String) -> [PlainPiece] {
    var pieces: [PlainPiece] = []
    func add(_ piece: String, tag: Bool) {
      if !tag, let last = pieces.last, !last.tag {
        pieces[pieces.count - 1] = PlainPiece(text: last.text + piece)
      } else {
        pieces.append(PlainPiece(text: piece, tag: tag))
      }
    }
    func walk(_ nodes: [StyledNode]) {
      for node in nodes {
        switch node {
        case .span(_, let children): walk(children)
        case .marker: break
        case .tag(let text): add(text, tag: true)
        case .text(let text), .link(let text, _): add(text, tag: false)
        }
      }
    }
    walk(styledTree(text))
    if let first = pieces.first, !first.tag {
      pieces[0] = PlainPiece(text: JavaScriptText.trimStart(first.text))
    }
    if let last = pieces.last, !last.tag {
      pieces[pieces.count - 1] = PlainPiece(text: JavaScriptText.trimEnd(last.text))
    }
    return pieces.filter { !$0.text.isEmpty }
  }

  /// a todo's text as a one-line summary shows it: its style markers dropped, its tags and web
  /// addresses kept whole.
  public static func styledPlain(_ text: String) -> String {
    plainPieces(text).map(\.text).joined()
  }
}

/// a piece of a todo's one-line summary: plain text, or a `#tag` drawn as a chip.
public struct PlainPiece: Sendable, Hashable {
  /// the piece's text.
  public let text: String
  /// whether it is a `#tag`.
  public let tag: Bool

  /// a piece of a one-line summary.
  public init(text: String, tag: Bool = false) {
    self.text = text
    self.tag = tag
  }
}
