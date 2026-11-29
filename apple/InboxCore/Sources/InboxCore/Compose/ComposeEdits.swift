import Foundation

/// a piece of a line of the body: words, or an inline image the editor shows as the image.
public enum ImagePiece: Hashable, Sendable {
  /// words, as typed.
  case words(String)
  /// an inline image, `![alt](cid:contentId)` in the markdown.
  case image(alt: String, contentId: String)
}

/// edits the composer makes to what's typed, as Android core's `compose/MarkdownEdits.kt`.
public enum ComposeEdits {
  private static let altDropped: Set<Character> = ["[", "]", "\\"]
  private static let imageReference = ComposePattern(
    #"!\[([^\]\n]*)]\(cid:([^"# + ComposePattern.space + #"()]+)\)"#, ignoreCase: true)

  /// the alt text of an inline image from `filename`: its name without the extension or brackets.
  public static func imageAlt(_ filename: String) -> String {
    var alt = String(filename.filter { !altDropped.contains($0) })
    if let dot = alt.lastIndex(of: "."), alt.index(after: dot) != alt.endIndex {
      alt = String(alt[..<dot])
    }
    return alt
  }

  /// the inline image reference for `filename`, its name without the extension as the alt text.
  public static func imageMarkdown(_ filename: String, contentId: String) -> String {
    "![\(imageAlt(filename))](cid:\(contentId))"
  }

  /// `text` cut into words and the inline images (`![alt](cid:id)`) among them, in order.
  public static func imagePieces(_ text: String) -> [ImagePiece] {
    let string = text as NSString
    var pieces: [ImagePiece] = []
    var at = 0
    for match in imageReference.matches(text) {
      if match.start > at {
        pieces.append(
          .words(string.substring(with: NSRange(location: at, length: match.start - at))))
      }
      pieces.append(.image(alt: match.group(1) ?? "", contentId: match.group(2) ?? ""))
      at = match.end
    }
    if at < string.length { pieces.append(.words(string.substring(from: at))) }
    return pieces
  }

  /// whether an inline image goes with the message: the body refers to it, or the quote of
  /// `quoteHtml` shows it.
  public static func sendsInlineImage(_ contentId: String, markdown: String, quoteHtml: String?)
    -> Bool
  {
    markdown.contains("cid:\(contentId)") || Compose.quotedContentIds(quoteHtml).contains(contentId)
  }
}
