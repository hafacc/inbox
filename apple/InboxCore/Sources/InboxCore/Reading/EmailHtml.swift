import Foundation
import SwiftSoup

/// a message body made safe to show, and the remote images it asks for.
public struct CleanHtml: Sendable, Hashable {
  /// sanitized body HTML, a fragment for inside `<body>`.
  public let html: String
  /// whether anything in it loads from the network.
  public let hasRemoteImages: Bool
  /// remote image URLs, absolute (`//host` taken as https), in order of appearance, without
  /// repeats.
  public let remoteImageUrls: [String]
  /// contents of its `color-scheme` and `supported-color-schemes` meta tags, which cleaning drops.
  public let colorSchemes: [String]
}

/// message HTML cleaning (web `web/src/lib/sanitize.ts`, Android `EmailHtml.kt`), pinned by
/// `shared/testdata/sanitize-fixtures.json`.
public enum EmailHtml {
  /// what an inline image that couldn't be fetched offline says, after its name and size.
  public static let opensOnline = "Opens when you're back online"

  /// an unfetched part's name (when it has one), size and ``opensOnline``, for its placeholder.
  public static func missingPartLabel(_ filename: String, size: Int64) -> String {
    [filename, TimeFormat.formatSize(size), opensOnline]
      .filter { piece in !piece.isEmpty }
      .joined(separator: " · ")
  }

  // the box an unfetched inline image shows instead; colors follow the text so dark mail suits
  // it.
  private static let missingImageStyle =
    "display:inline-block;padding:6px 10px;border:1px dashed currentColor;border-radius:8px;"
    + "font-size:12px;opacity:0.7"

  private static let colorSchemeMetas: Set<String> = ["color-scheme", "supported-color-schemes"]
  private static let imageAttributes = ["src", "background", "poster"]
  // wrappers looked through for a body's first or last paragraph; they have no margins of their
  // own.
  private static let marginlessWrappers: Set<String> = [
    "div", "center", "section", "article", "main", "header", "footer",
  ]
  // elements that show nothing, passed over when looking for the first or last paragraph.
  private static let unshown: Set<String> = ["style", "meta", "link", "title"]

  /// a CSS `url(...)` reference; the second group is the URL.
  static var cssUrl: Regex<(Substring, Substring, Substring)> {
    /url\(\s*(['"]?)([^'")]+)\1\s*\)/.ignoresCase()
  }

  /// whether an image source loads from the network (rather than `data:`, `blob:` or `cid:`).
  public static func isRemoteUrl(_ url: String) -> Bool {
    url.firstMatch(of: /^\s*(https?:)?\/\//.ignoresCase()) != nil
  }

  /// a remote image URL made absolute: protocol-relative ones become https.
  public static func absoluteImageUrl(_ url: String) -> String {
    let trimmed = JavaScriptText.trim(url)
    return trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
  }

  // mail's layout vocabulary: tables, fonts, inline styles. No scripts, forms, frames, objects or
  // <base>.
  private static func safelist() throws -> Whitelist {
    try Whitelist.relaxed()
      .addTags(
        "style", "font", "center", "hr", "abbr", "address", "bdi", "bdo", "del", "ins", "mark",
        "s", "small", "wbr", "article", "section", "header", "footer", "main", "nav", "aside",
        "figure", "figcaption", "picture", "time"
      )
      .addAttributes(
        ":all", "style", "class", "id", "dir", "lang", "title", "align", "valign", "width",
        "height", "bgcolor", "background", "border", "color"
      )
      .addAttributes("table", "cellpadding", "cellspacing", "frame", "rules")
      .addAttributes("td", "nowrap")
      .addAttributes("th", "nowrap")
      .addAttributes("font", "face", "size")
      .addAttributes("img", "srcset")
      .addAttributes("a", "name", "target", "rel")
      .addProtocols("img", "src", "http", "https", "data", "cid")
      .addProtocols("a", "href", "http", "https", "mailto", "tel")
      .removeProtocols("a", "href", "ftp")
      .preserveRelativeLinks(false)
  }

  /// the entries of a `srcset`: URL and descriptor.
  private static func srcsetUrls(_ value: String) -> [String] {
    value.split(separator: /,(?=\s*\S)/)
      .map { entry in JavaScriptText.trim(String(entry)) }
      .filter { entry in !entry.isEmpty }
      .map { entry in
        String(entry.unicodeScalars.prefix { scalar in !JavaScriptText.isWhitespace(scalar) })
      }
  }

  // the content id a `cid:` URL names, without angle brackets; nil for any other URL.
  private static func cidOf(_ value: String) -> String? {
    guard value.firstMatch(of: /^\s*cid:/.ignoresCase()) != nil else { return nil }
    var contentId = String(JavaScriptText.trim(value).dropFirst(4))
    if contentId.hasPrefix("<") { contentId.removeFirst() }
    if contentId.hasSuffix(">") { contentId.removeLast() }
    return contentId
  }

  /// sanitize message HTML with an allow-list: no scripts, forms, frames or event handlers; `cid:`
  /// images swapped for the data URLs in `cidUrls`, and an `<img>` whose part couldn't be fetched
  /// (offline) swapped for a small box with its label from `cidMissing`; links opened without a
  /// referrer and with their click-tracking wrappers taken off (``Links/unwrapLink(_:)``); remote
  /// images reported and left in place for the view's policy to block until shown; a leading
  /// paragraph's top margin and a trailing one's bottom margin dropped.
  ///
  /// ```swift
  /// let clean = EmailHtml.cleanMessageHtml(body.html ?? "", cidUrls: ["logo@x": dataUrl])
  /// ```
  public static func cleanMessageHtml(
    _ html: String, cidUrls: [String: String], cidMissing: [String: String] = [:]
  ) -> CleanHtml {
    do {
      return try clean(html, cidUrls: cidUrls, cidMissing: cidMissing)
    } catch {
      return CleanHtml(html: "", hasRemoteImages: false, remoteImageUrls: [], colorSchemes: [])
    }
  }

  private static func clean(
    _ html: String, cidUrls: [String: String], cidMissing: [String: String]
  ) throws -> CleanHtml {
    let dirty = try SwiftSoup.parseBodyFragment(html)
    var colorSchemes: [String] = []
    for meta in try dirty.getElementsByTag("meta") {
      let name = JavaScriptText.trim(try meta.attr("name")).lowercased()
      if colorSchemeMetas.contains(name) && meta.hasAttr("content") {
        colorSchemes.append(try meta.attr("content"))
      }
    }
    // the safelist drops scheme-less URLs, so protocol-relative images would vanish rather than be
    // blocked.
    for element in try dirty.body()?.getAllElements() ?? Elements() {
      for attribute in imageAttributes where element.hasAttr(attribute) {
        let value = JavaScriptText.trim(try element.attr(attribute))
        if value.hasPrefix("//") { try element.attr(attribute, "https:\(value)") }
      }
    }
    let cleaned = try Cleaner(headWhitelist: nil, bodyWhitelist: safelist()).clean(dirty)
    guard let body = cleaned.body() else {
      return CleanHtml(
        html: "", hasRemoteImages: false, remoteImageUrls: [], colorSchemes: colorSchemes)
    }
    var remote: [String] = []
    func note(_ url: String) {
      let absolute = absoluteImageUrl(url)
      if !remote.contains(absolute) { remote.append(absolute) }
    }
    func noteCss(_ css: String) {
      for match in css.matches(of: cssUrl) where isRemoteUrl(String(match.2)) {
        note(String(match.2))
      }
    }
    for element in try body.getAllElements() {
      if element.tagNameNormal() == "img", let contentId = cidOf(try element.attr("src")),
        cidUrls[contentId] == nil, let missing = cidMissing[contentId]
      {
        let box = try cleaned.createElement("span")
        try box.attr("data-cid-missing", "")
        try box.attr("style", missingImageStyle)
        try box.text(missing)
        try element.replaceWith(box)
        continue
      }
      for attribute in imageAttributes + ["srcset"] where element.hasAttr(attribute) {
        let value = try element.attr(attribute)
        if let contentId = cidOf(value) {
          if let url = cidUrls[contentId] {
            try element.attr(attribute, url)
          } else {
            try element.removeAttr(attribute)
          }
        } else if attribute == "srcset" {
          let urls = srcsetUrls(value)
          for url in urls where isRemoteUrl(url) { note(url) }
          if urls.isEmpty { try element.removeAttr(attribute) }
        } else if isRemoteUrl(value) {
          note(value)
        }
      }
      let style = try element.attr("style")
      if !style.isEmpty { noteCss(style) }
      if element.tagNameNormal() == "style" { noteCss(element.data()) }
      if element.tagNameNormal() == "a" {
        try element.attr("rel", "noopener noreferrer")
        try unwrapHref(element)
      }
    }
    try trimEdgeMargins(body)
    // pretty printing would add whitespace that shows in `white-space: pre` mail.
    cleaned.outputSettings().prettyPrint(pretty: false)
    return CleanHtml(
      html: try body.html(), hasRemoteImages: !remote.isEmpty, remoteImageUrls: remote,
      colorSchemes: colorSchemes)
  }

  private static func unwrapHref(_ link: Element) throws {
    guard link.hasAttr("href") else { return }
    let href = try link.attr("href")
    guard href.firstMatch(of: /^\s*https?:/.ignoresCase()) != nil else { return }
    let real = Links.unwrapLink(JavaScriptText.trim(href))
    if real != href && real.firstMatch(of: /^(https?:|mailto:|tel:)/.ignoresCase()) != nil {
      try link.attr("href", real)
    }
  }

  // the element at one edge of `parent` (its first or last shown child), or nil when text or
  // nothing is there.
  private static func edgeElement(_ parent: Element, last: Bool) -> Element? {
    let children = last ? parent.getChildNodes().reversed() : parent.getChildNodes()
    for child in children {
      if let text = child as? TextNode {
        if !JavaScriptText.trim(text.getWholeText()).isEmpty { return nil }
      } else if let element = child as? Element, !unshown.contains(element.tagNameNormal()) {
        return element
      }
    }
    return nil
  }

  /// drop the top margin of a body's leading paragraph and the bottom margin of its trailing one
  /// (looking through plain wrappers), so mail written as paragraphs (Thunderbird's) gets no extra
  /// space above or below.
  private static func trimEdgeMargins(_ body: Element) throws {
    for (last, property) in [(false, "margin-top"), (true, "margin-bottom")] {
      var element = edgeElement(body, last: last)
      while let wrapper = element, marginlessWrappers.contains(wrapper.tagNameNormal()) {
        element = edgeElement(wrapper, last: last)
      }
      if let paragraph = element, paragraph.tagNameNormal() == "p" {
        let style = JavaScriptText.trim(try paragraph.attr("style"))
        let separator = style.isEmpty || style.hasSuffix(";") ? "" : ";"
        try paragraph.attr("style", "\(style)\(separator)\(property):0")
      }
    }
  }

  /// a plain-text body as HTML: escaped, with its line breaks kept but its trailing whitespace
  /// dropped and its web addresses (``WebLinks/webLinkPieces(_:)``) as links.
  public static func plainTextHtml(_ text: String) -> String {
    var trimmed = text.unicodeScalars
    while let last = trimmed.last, JavaScriptText.isWhitespace(last) { trimmed.removeLast() }
    let pieces = WebLinks.webLinkPieces(String(trimmed)).map { piece in
      let shown = Format.escapeHtml(piece.text)
      if let href = piece.href {
        return "<a href=\"\(Format.escapeHtml(href))\">\(shown)</a>"
      } else {
        return shown
      }
    }
    return "<div style=\"white-space:pre-wrap\">\(pieces.joined())</div>"
  }

  /// content-Security-Policy for a message view; remote images only once the reader allows them.
  public static func messageCsp(showImages: Bool) -> String {
    let images = showImages ? "https: http: data: blob:" : "data: blob:"
    return [
      "default-src 'none'", "img-src \(images)", "style-src 'unsafe-inline'", "font-src data:",
    ].joined(separator: "; ")
  }

  private static let plainColorWords: Set<String> = [
    "white", "transparent", "none", "inherit", "initial", "unset", "",
  ]
  // channels above this read as white.
  private static let nearWhite = 235.0

  // whether a CSS background value is white, near white or nothing; anything unreadable counts as
  // a color.
  private static func plainBackground(_ value: String) -> Bool {
    var color = JavaScriptText.trim(value)
    if color.hasSuffix("!important") { color = JavaScriptText.trim(String(color.dropLast(10))) }
    color = color.lowercased()
    if color.contains("url(") || color.contains("gradient(") { return false }
    if plainColorWords.contains(color) { return true }
    if let match = color.wholeMatch(of: /#([0-9a-f]{3}|[0-9a-f]{6})/) {
      let digits = Array(match.1)
      let full = digits.count == 3 ? digits.flatMap { digit in [digit, digit] } : digits
      return stride(from: 0, to: 6, by: 2).allSatisfy { start in
        (Int(String(full[start..<start + 2]), radix: 16) ?? 0) > Int(nearWhite)
      }
    }
    if let match = color.wholeMatch(of: /rgba?\(([^)]*)\)/) {
      let parts = match.1.split { character in ", /".contains(character) }
        .map { part in Double(JavaScriptText.trim(String(part))) ?? 0 }
      if parts.count >= 4 && parts[3] == 0 {
        return true
      } else {
        return parts.prefix(3).allSatisfy { part in part > nearWhite }
      }
    }
    return false
  }

  private static var backgroundDeclaration: Regex<(Substring, Substring)> {
    /background(?:-color|-image)?\s*:\s*([^;]+)/.ignoresCase()
  }

  /// whether sanitized message HTML draws a background of its own (a colored or pictured `bgcolor`,
  /// `background` or CSS background), as a designed message does.
  ///
  /// Plain mail, whose backgrounds are all white or none, can be drawn straight on the page instead
  /// (dark mail's `plain`).
  public static func hasOwnBackground(_ cleanHtml: String) -> Bool {
    guard let document = try? SwiftSoup.parseBodyFragment(cleanHtml),
      let elements = try? document.body()?.getAllElements()
    else { return false }
    for element in elements {
      if element.hasAttr("background") { return true }
      if element.hasAttr("bgcolor"), !plainBackground((try? element.attr("bgcolor")) ?? "") {
        return true
      }
      let style = (try? element.attr("style")) ?? ""
      if style.matches(of: backgroundDeclaration).contains(where: { match in
        !plainBackground(String(match.1))
      }) {
        return true
      }
    }
    let sheets = (try? document.getElementsByTag("style")) ?? Elements()
    return sheets.contains { sheet in
      sheet.data().matches(of: backgroundDeclaration).contains { match in
        !plainBackground(String(match.1))
      }
    }
  }
}
