import InboxCore
import SwiftUI

/// a todo's text as latr shows it (InboxCore's `StyledText`), as Android's `styledTodoText`
/// draws it at rest: the first line in semibold, `*bold*` and `_italic_` spans styled without
/// their markers, `#tags` in their label's tone on a soft chip, and web addresses as links when asked.
enum TodoStyling {
  /// how strong a tag's chip is against the tag's color.
  private static let chipOpacity = 0.12
  /// a thin space each side of a tag, inside its chip, so the chip has room around the name.
  private static let tagPad = "\u{2009}"

  /// `text` styled in `font` and `color`; `tagTones` maps a tag's key to the tone of the label it
  /// names, and with `links` its web addresses open when tapped.
  static func styled(
    _ text: String, font: Font, color: Color, paper: Paper, tagTones: [String: String] = [:],
    links: Bool = false
  ) -> AttributedString {
    let style = Style(
      font: font, color: color, paper: paper, tagTones: tagTones, links: links)
    var whole = AttributedString()
    let firstLineEnd = text.firstIndex(of: "\n").map {
      text.distance(from: text.startIndex, to: $0)
    }
    var offset = 0
    render(
      StyledText.styledTree(text), into: &whole, style: style, emphasis: Emphasis(),
      firstLineEnd: firstLineEnd, offset: &offset)
    return whole
  }

  /// `tag` in `color` on its soft chip, with a thin space each side, as a todo's text draws a tag.
  static func chip(_ tag: AttributedString, color: Color) -> AttributedString {
    var tag = tag
    tag.foregroundColor = color
    var chip = AttributedString(tagPad) + tag + AttributedString(tagPad)
    chip.backgroundColor = color.opacity(chipOpacity)
    return chip
  }

  /// what a styled run is drawn with.
  private struct Style {
    var font: Font
    var color: Color
    var paper: Paper
    var tagTones: [String: String]
    var links: Bool
  }

  /// the spans a run sits in.
  private struct Emphasis {
    var bold = false
    var italic = false
  }

  private static func render(
    _ nodes: [StyledNode], into whole: inout AttributedString, style: Style, emphasis: Emphasis,
    firstLineEnd: Int?, offset: inout Int
  ) {
    for node in nodes {
      switch node {
      case .text(let text):
        whole += lines(text, style: style, emphasis: emphasis, firstLineEnd, &offset)
      case .marker(let text):
        // only counted: shown text is never typed into, so its markers are left out.
        offset += text.count
      case .tag(let text):
        let tone = style.tagTones[Tags.tagKey(String(text.dropFirst()))]
        let tagColor = tone.map(style.paper.tone) ?? style.paper.accentStrong
        whole += chip(
          lines(text, style: style, emphasis: emphasis, firstLineEnd, &offset), color: tagColor)
      case .link(let text, let href):
        var link = lines(text, style: style, emphasis: emphasis, firstLineEnd, &offset)
        if style.links, let url = URL(string: href) {
          link.link = url
          link.foregroundColor = style.paper.accentStrong
          link.underlineStyle = .single
        }
        whole += link
      case .span(let spanStyle, let children):
        var inner = emphasis
        if spanStyle == .bold { inner.bold = true }
        if spanStyle == .italic { inner.italic = true }
        render(
          children, into: &whole, style: style, emphasis: inner, firstLineEnd: firstLineEnd,
          offset: &offset)
      }
    }
  }

  /// `text`, which starts `offset` characters into the todo, in its weight: bold in a bold span,
  /// else semibold while on the first line.
  private static func lines(
    _ text: String, style: Style, emphasis: Emphasis, _ firstLineEnd: Int?, _ offset: inout Int
  ) -> AttributedString {
    let start = offset
    offset += text.count
    let firstLineCount = max(0, min(text.count, (firstLineEnd ?? Int.max) - start))
    var result = AttributedString()
    let pieces = [
      (String(text.prefix(firstLineCount)), true), (String(text.dropFirst(firstLineCount)), false),
    ]
    for (piece, onFirstLine) in pieces where !piece.isEmpty {
      var run = AttributedString(piece)
      let weight: Font.Weight = emphasis.bold ? .bold : onFirstLine ? .semibold : .regular
      run.font = emphasis.italic ? style.font.weight(weight).italic() : style.font.weight(weight)
      run.foregroundColor = style.color
      result += run
    }
    return result
  }
}
