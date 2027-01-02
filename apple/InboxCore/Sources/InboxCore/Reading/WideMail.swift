import Foundation
import SwiftSoup

/// layout and image rewrites for a cleaned body about to show (Android's `fitWideLayouts` and
/// `absoluteImages`).
extension EmailHtml {
  // layout elements a fixed width can push past the view, as web's frame narrows them.
  private static let fittedTags: Set<String> = ["table", "td", "th", "div", "center"]

  private static var widthAttribute: Regex<(Substring, Substring, Substring?)> {
    /^\s*(\d+(?:\.\d+)?)\s*(px)?\s*$/.ignoresCase()
  }

  private static var styleWidth: Regex<(Substring, Substring)> {
    /(?:^|[;\s])(?:min-)?width\s*:\s*(\d+(?:\.\d+)?)px/.ignoresCase()
  }

  // the widest fixed width, in CSS pixels, that an element's `width` attribute or inline style
  // asks for; 0 for none.
  private static func ownWidth(_ element: Element) -> Double {
    let attribute =
      ((try? element.attr("width")) ?? "").wholeMatch(of: widthAttribute)
      .flatMap { match in Double(match.1) } ?? 0
    let styled =
      ((try? element.attr("style")) ?? "").matches(of: styleWidth)
      .compactMap { match in Double(match.1) }.max() ?? 0
    return max(attribute, styled)
  }

  // a table's first row: a `tr` child, or the first `tr` of a `tbody` or `thead` child.
  private static func firstRow(_ table: Element) -> Element? {
    for child in table.children() {
      switch child.tagNameNormal() {
      case "tr": return child
      case "tbody", "thead":
        if let row = child.children().first(where: { row in row.tagNameNormal() == "tr" }) {
          return row
        }
      default: continue
      }
    }
    return nil
  }

  // how wide an element asks to be; a table is also as wide as the fixed cells of its first row
  // together.
  private static func declaredWidth(_ element: Element) -> Double {
    if element.tagNameNormal() == "table" {
      let cells =
        firstRow(element)?.children().filter { cell in
          ["td", "th"].contains(cell.tagNameNormal())
        } ?? []
      return max(ownWidth(element), cells.map(ownWidth).reduce(0, +))
    } else {
      return ownWidth(element)
    }
  }

  /// narrow fixed-width layouts (a 600px newsletter table on a phone) to a view `viewWidth` CSS
  /// pixels wide, so the mail wraps instead of running past the view's edge, as web's frame does
  /// with the widths it measures.
  ///
  /// The message view runs no script, so the widths are the ones the HTML states: each table, cell,
  /// div or center whose `width` attribute or inline `width` / `min-width` is wider than the view
  /// is set to fill it instead. Mail that already fits comes back unchanged.
  public static func fitWideLayouts(_ cleanHtml: String, viewWidth: Int) -> String {
    guard viewWidth > 0, let document = try? SwiftSoup.parseBodyFragment(cleanHtml),
      let body = document.body(), let elements = try? body.getAllElements()
    else { return cleanHtml }
    let wide = elements.filter { element in
      fittedTags.contains(element.tagNameNormal()) && declaredWidth(element) > Double(viewWidth)
    }
    if wide.isEmpty { return cleanHtml }
    do {
      for element in wide {
        let fill = element.tagNameNormal() == "table" ? "100%" : "auto"
        let style = JavaScriptText.trim(try element.attr("style"))
        let separator = style.isEmpty || style.hasSuffix(";") ? "" : ";"
        try element.attr(
          "style",
          "\(style)\(separator)width:\(fill)!important;min-width:0!important;"
            + "max-width:100%!important")
      }
      document.outputSettings().prettyPrint(pretty: false)
      return try body.html()
    } catch {
      return cleanHtml
    }
  }

  // what an image reference becomes: the URL it loads from, itself when it is local (`data:`,
  // `blob:`, `cid:` or relative), or nil when its scheme must not load.
  private static func rewrittenImage(_ raw: String) -> String? {
    let value = JavaScriptText.trim(raw)
    if value.hasPrefix("//") {
      return "https:\(value)"
    } else if value.firstMatch(of: /^https?:\/\//.ignoresCase()) != nil {
      return value
    } else if value.firstMatch(of: /^(data|blob|cid):/.ignoresCase()) != nil
      || value.firstMatch(of: /^[a-z][a-z0-9+.\-]*:/.ignoresCase()) == nil
    {
      return raw
    } else {
      return nil
    }
  }

  private static func rewriteCss(_ css: String) -> String {
    css.replacing(cssUrl) { match in
      rewrittenImage(String(match.2)).map { url in
        "url('\(url.replacingOccurrences(of: "'", with: "%27"))')"
      } ?? "none"
    }
  }

  /// a cleaned message ready to load its images from the sender: `//` sources made `https:` (the
  /// view has no base URL to resolve them against) and references of any other scheme taken out.
  public static func absoluteImages(_ cleanHtml: String) -> String {
    guard let document = try? SwiftSoup.parseBodyFragment(cleanHtml), let body = document.body()
    else { return cleanHtml }
    do {
      var removals: [Element] = []
      for element in try body.getAllElements() {
        let isImage = element.tagNameNormal() == "img"
        if element.hasAttr("srcset") {
          let kept = try element.attr("srcset").split(separator: ",").compactMap { entry in
            let parts = JavaScriptText.trim(String(entry)).split(whereSeparator: \.isWhitespace)
            return parts.first.flatMap { first in rewrittenImage(String(first)) }.map { url in
              ([url] + parts.dropFirst().map(String.init)).joined(separator: " ")
            }
          }
          if kept.isEmpty {
            try element.removeAttr("srcset")
          } else {
            try element.attr("srcset", kept.joined(separator: ", "))
          }
        }
        if isImage && element.hasAttr("src") {
          if let url = rewrittenImage(try element.attr("src")) {
            try element.attr("src", url)
          } else if element.hasAttr("srcset") {
            try element.removeAttr("src")
          } else {
            removals.append(element)
          }
        }
        if element.hasAttr("background") {
          if let url = rewrittenImage(try element.attr("background")) {
            try element.attr("background", url)
          } else {
            try element.removeAttr("background")
          }
        }
        if element.hasAttr("style") {
          try element.attr("style", rewriteCss(try element.attr("style")))
        }
        if element.tagNameNormal() == "style" {
          let css = rewriteCss(element.data())
          element.empty()
          try element.appendChild(DataNode(Array(css.utf8), []))
        }
      }
      for element in removals { try element.remove() }
      document.outputSettings().prettyPrint(pretty: false)
      return try body.html()
    } catch {
      return cleanHtml
    }
  }
}
