import Foundation

/// a web address in a text, from `start` up to (not including) `end`, in UTF-16 units.
public struct WebLink: Sendable, Hashable {
  /// where it starts, in UTF-16 units.
  public let start: Int
  /// where it ends (exclusive), in UTF-16 units.
  public let end: Int
  /// where it leads: the address as written, `https://` put before a bare domain, unwrapped.
  public let href: String

  /// make a link from its range and where it leads.
  public init(start: Int, end: Int, href: String) {
    self.start = start
    self.end = end
    self.href = href
  }
}

/// a piece of a text: plain, or a web address with where it leads.
public struct WebLinkPiece: Sendable, Hashable {
  /// the piece's text.
  public let text: String
  /// where it leads, or nil for plain text.
  public let href: String?

  /// make a piece from its text and where it leads.
  public init(text: String, href: String?) {
    self.text = text
    self.href = href
  }
}

/// web addresses in plain text (a todo's text, a plain-text email body), found so they can be
/// shown as links (`shared/src/web-links.ts`).
public enum WebLinks {
  // common top-level domains, without those that are also common file extensions (md, py, sh, rs,
  // pl, zip, mov) or everyday words (is, to, do, so).
  private static let topLevelDomains: Set<String> = [
    "com", "net", "org", "edu", "gov", "mil", "int", "info", "biz", "name", "pro", "mobi",
    "app", "dev", "io", "ai", "co", "me", "tv", "cc", "fm", "gg", "ly", "gl", "xyz",
    "online", "site", "tech", "store", "shop", "blog", "cloud", "page", "news", "art",
    "design", "email", "club", "top", "wiki", "link", "space", "website", "today", "eu",
    "asia", "us", "uk", "ca", "au", "nz", "ie", "de", "fr", "es", "it", "nl", "be", "ch",
    "at", "se", "no", "dk", "fi", "pt", "cz", "sk", "hu", "ro", "gr", "tr", "il", "za",
    "jp", "cn", "kr", "tw", "hk", "sg", "in", "br", "mx", "ar", "cl", "ru", "ua",
  ]

  // a link never starts right after one of these: a word, an email address, or a longer address.
  private static let notBefore = Set("@.-/+%=&#~\\".utf16)
  private static let trailingPunctuation = Set("?!.,:;*_~'\"".utf16)
  private static let linkSchemes: Set<String> = ["http", "https", "mailto"]

  /// `href` trimmed and with its scheme in lower case when that scheme is http, https or mailto;
  /// nil for any other scheme or none, so a `javascript:` address is never linked or opened.
  public static func safeHref(_ href: String) -> String? {
    let trimmed = JavaScriptText.trim(href)
    if let scheme = schemeOf(trimmed)?.lowercased(), linkSchemes.contains(scheme) {
      return scheme + JavaScriptText.string(trimmed.utf16.dropFirst(scheme.utf16.count))
    } else {
      return nil
    }
  }

  // the scheme `^([a-z][a-z0-9+.-]*):` (any case) starts with, or nil.
  private static func schemeOf(_ text: String) -> String? {
    let units = Array(text.utf16)
    guard let first = units.first, isAsciiLetter(first) else { return nil }
    var index = 1
    while index < units.count,
      isAsciiLetter(units[index]) || isAsciiDigit(units[index])
        || "+.-".utf16.contains(units[index])
    {
      index += 1
    }
    if index < units.count, units[index] == colon {
      return JavaScriptText.string(units[0..<index])
    } else {
      return nil
    }
  }

  /// the web addresses in `text`, in order.
  ///
  /// `http://` and `https://` URLs, and bare domains ending in a known top-level domain with an
  /// optional port and path (`example.com/x`, `www.example.com`). One never starts inside a word,
  /// an email address or a `#tag`, and its trailing punctuation and unmatched closing parentheses
  /// are left out (`see example.com.` links `example.com`).
  public static func findWebLinks(_ text: String) -> [WebLink] {
    let units = Array(text.utf16)
    var links: [WebLink] = []
    var index = 0
    while index < units.count {
      let free =
        index == 0
        || (!JavaScriptText.unitIsLetterOrNumber(units[index - 1])
          && !notBefore.contains(units[index - 1]))
      let link =
        free && JavaScriptText.unitIsLetterOrNumber(units[index])
        ? linkAt(units, index) : nil
      if let link {
        links.append(link)
        index = link.end
      } else {
        index += 1
      }
    }
    return links
  }

  /// cut `text` into plain pieces and the web addresses between them, in order.
  public static func webLinkPieces(_ text: String) -> [WebLinkPiece] {
    let units = Array(text.utf16)
    var pieces: [WebLinkPiece] = []
    var position = 0
    for link in findWebLinks(text) {
      if link.start > position {
        pieces.append(
          WebLinkPiece(text: JavaScriptText.string(units[position..<link.start]), href: nil))
      }
      pieces.append(
        WebLinkPiece(text: JavaScriptText.string(units[link.start..<link.end]), href: link.href))
      position = link.end
    }
    if position < units.count {
      pieces.append(WebLinkPiece(text: JavaScriptText.string(units[position...]), href: nil))
    }
    return pieces
  }

  /// a link's address as typed: trimmed, with `https://` put before one without a scheme
  /// (`example.com`); nil for any scheme but http, https and mailto (see ``safeHref(_:)``).
  public static func linkAddress(_ typed: String) -> String? {
    let address = JavaScriptText.trim(typed)
    if schemeOf(address) != nil {
      return safeHref(address)
    } else {
      return "https://\(address)"
    }
  }

  /// the web address that ends the last word of `before` (the text up to a space or line break
  /// just typed), trailing punctuation aside, with where it leads as written (`https://` put
  /// before a bare domain, not unwrapped); nil when that word holds none or it follows an unclosed
  /// backtick.
  public static func finishedWebLink(_ before: String) -> WebLink? {
    let units = Array(before.utf16)
    guard let link = findWebLinks(before).last,
      !units[link.end...].contains(where: { unit in JavaScriptText.isWhitespace(UInt32(unit)) })
    else { return nil }
    let backticks = units[..<link.start].filter { unit in unit == UInt16(UInt8(ascii: "`")) }
    // after an unclosed backtick it is inline code being typed.
    guard backticks.count % 2 == 0,
      let href = linkAddress(JavaScriptText.string(units[link.start..<link.end]))
    else { return nil }
    return WebLink(start: link.start, end: link.end, href: href)
  }

  private static let colon = UInt16(UInt8(ascii: ":"))
  private static let slash = UInt16(UInt8(ascii: "/"))
  private static let period = UInt16(UInt8(ascii: "."))
  private static let underscore = UInt16(UInt8(ascii: "_"))
  private static let openParenthesis = UInt16(UInt8(ascii: "("))
  private static let closeParenthesis = UInt16(UInt8(ascii: ")"))

  private static func isAsciiLetter(_ unit: UInt16) -> Bool {
    (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
  }

  private static func isAsciiDigit(_ unit: UInt16) -> Bool {
    (0x30...0x39).contains(unit)
  }

  private static func isAsciiAlphanumeric(_ unit: UInt16) -> Bool {
    isAsciiLetter(unit) || isAsciiDigit(unit)
  }

  // whether a unit may run on in a URL: `[^\s<>"]`.
  private static func isUrlUnit(_ unit: UInt16) -> Bool {
    !JavaScriptText.isWhitespace(UInt32(unit)) && !"<>\"".utf16.contains(unit)
  }

  // where `link` ends once its trailing punctuation and unmatched closing parentheses are left out.
  private static func trimmedLength(_ link: ArraySlice<UInt16>, least: Int) -> Int {
    var length = link.count
    let base = link.startIndex
    while length > least {
      let last = link[base + length - 1]
      if trailingPunctuation.contains(last) {
        length -= 1
      } else if last == closeParenthesis {
        let kept = link[base..<base + length]
        let opens = kept.filter { unit in unit == openParenthesis }.count
        let closes = kept.filter { unit in unit == closeParenthesis }.count
        if closes > opens {
          length -= 1
        } else {
          return length
        }
      } else {
        return length
      }
    }
    return length
  }

  // the end of `^https?://[^\s<>"]+` (any case) matched at `index`, or nil.
  private static func schemeMatchEnd(_ units: [UInt16], _ index: Int) -> Int? {
    let lower = units[index...].prefix(8).map { unit in isAsciiLetter(unit) ? unit | 0x20 : unit }
    let http = Array("http".utf16)
    guard lower.starts(with: http) else { return nil }
    var position = index + 4
    if position < units.count, units[position] | 0x20 == UInt16(UInt8(ascii: "s")),
      isAsciiLetter(units[position])
    {
      position += 1
    }
    guard position + 2 < units.count, units[position] == colon,
      units[position + 1] == slash, units[position + 2] == slash
    else { return nil }
    position += 3
    let runStart = position
    while position < units.count, isUrlUnit(units[position]) { position += 1 }
    return position > runStart ? position : nil
  }

  // the end of a domain label (`[a-z0-9](?:[a-z0-9-]*[a-z0-9])?`, any case) at `index`, or nil.
  private static func labelEnd(_ units: [UInt16], _ index: Int) -> Int? {
    guard index < units.count, isAsciiAlphanumeric(units[index]) else { return nil }
    var position = index + 1
    var end = position
    while position < units.count,
      isAsciiAlphanumeric(units[position]) || units[position] == UInt16(UInt8(ascii: "-"))
    {
      if isAsciiAlphanumeric(units[position]) { end = position + 1 }
      position += 1
    }
    return end
  }

  // the end of a bare domain (a label, then one or more `.label`) at `index`, or nil.
  private static func domainEnd(_ units: [UInt16], _ index: Int) -> Int? {
    if var end = labelEnd(units, index) {
      var labels = 1
      while end < units.count, units[end] == period, let next = labelEnd(units, end + 1) {
        end = next
        labels += 1
      }
      return labels > 1 ? end : nil
    } else {
      return nil
    }
  }

  // whether `_` runs at `index` close a style: `^_+(?![\p{L}\p{N}@])`.
  private static func closesStyle(_ units: [UInt16], _ index: Int) -> Bool {
    var position = index
    while position < units.count, units[position] == underscore { position += 1 }
    let run = position - index
    if run == 0 {
      return false
    } else if run >= 2 {
      return true
    } else {
      if let next = JavaScriptText.codePoint(at: position, in: units) {
        return !JavaScriptText.isLetterOrNumber(next) && next != UInt32(UInt8(ascii: "@"))
      } else {
        return true
      }
    }
  }

  // whether the rest of an email address's local part up to its `@` follows: `^[\w.%+-]*@`.
  private static func restOfAddress(_ units: [UInt16], _ index: Int) -> Bool {
    var position = index
    while position < units.count,
      isAsciiAlphanumeric(units[position]) || "_.%+-".utf16.contains(units[position])
    {
      position += 1
    }
    return position < units.count && units[position] == UInt16(UInt8(ascii: "@"))
  }

  // the length of a port `^:\d{1,5}(?![\p{L}\p{N}])` at `index`, or 0.
  private static func portLength(_ units: [UInt16], _ index: Int) -> Int {
    guard index < units.count, units[index] == colon else { return 0 }
    var position = index + 1
    while position < units.count, position - index - 1 < 5, isAsciiDigit(units[position]) {
      position += 1
    }
    guard position > index + 1 else { return 0 }
    if let next = JavaScriptText.codePoint(at: position, in: units),
      JavaScriptText.isLetterOrNumber(next)
    {
      return 0
    } else {
      return position - index
    }
  }

  // the length of a path `^[/?#][^\s<>"]*` at `index`, or 0.
  private static func pathLength(_ units: [UInt16], _ index: Int) -> Int {
    if index < units.count, "/?#".utf16.contains(units[index]) {
      var position = index + 1
      while position < units.count, isUrlUnit(units[position]) { position += 1 }
      return position - index
    } else {
      return 0
    }
  }

  // the link starting at `index`, or nil.
  private static func linkAt(_ units: [UInt16], _ index: Int) -> WebLink? {
    if let schemeEnd = schemeMatchEnd(units, index) {
      let matched = units[index..<schemeEnd]
      let prefix = (matched.firstRange(of: [slash, slash])?.lowerBound ?? index) - index + 2
      let length = trimmedLength(matched, least: prefix)
      if length == prefix {
        return nil
      } else {
        let link = JavaScriptText.string(units[index..<index + length])
        return WebLink(start: index, end: index + length, href: leadsTo(link))
      }
    }
    guard let hostEnd = domainEnd(units, index) else { return nil }
    let host = units[index..<hostEnd]
    let lastPeriod = host.lastIndex(of: period) ?? index
    let topLevel = JavaScriptText.string(units[(lastPeriod + 1)..<hostEnd]).lowercased()
    guard topLevelDomains.contains(topLevel) else { return nil }
    if restOfAddress(units, hostEnd)
      || (hostEnd < units.count && JavaScriptText.unitIsLetterOrNumber(units[hostEnd]))
    {
      return nil
    }
    if hostEnd < units.count, units[hostEnd] == underscore, !closesStyle(units, hostEnd) {
      return nil
    }
    var end = hostEnd + portLength(units, hostEnd)
    let path = pathLength(units, end)
    if path > 0 {
      end = index + trimmedLength(units[index..<end + path], least: end - index)
    }
    let link = JavaScriptText.string(units[index..<end])
    return WebLink(start: index, end: end, href: leadsTo("https://\(link)"))
  }

  // where an http(s) `link` leads: unwrapped, its scheme in lower case; itself when what it wraps
  // isn't a web address.
  private static func leadsTo(_ link: String) -> String {
    safeHref(Links.unwrapLink(link)) ?? safeHref(link) ?? link
  }
}
