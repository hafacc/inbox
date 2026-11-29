import Foundation

/// the message a reply quotes.
public struct QuotedMessage: Sendable, Hashable, Codable {
  /// its sender (the first `From` mailbox).
  public let from: Mailbox
  /// when it was sent, epoch milliseconds (its `Date`, or Gmail's `internalDate`).
  public let date: Int64
  /// its plain-text body.
  public let text: String
  /// its HTML body, or nil to quote `text` in the HTML part too.
  public let html: String?

  /// make a quoted message.
  public init(from: Mailbox, date: Int64, text: String, html: String?) {
    self.from = from
    self.date = date
    self.text = text
    self.html = html
  }
}

/// a body split into what the sender wrote and the quoted message trailing it.
public struct QuoteSplit: Sendable, Hashable {
  /// everything before the quote; the whole input when there is none.
  public let body: String
  /// the trailing quote, attribution line included, or nil when none was found.
  public let quote: String?

  /// make a split.
  public init(body: String, quote: String?) {
    self.body = body
    self.quote = quote
  }
}

/// quoting the message a reply answers, and finding the quote in a received body
/// (`shared/src/compose/quote.ts`).
public enum ComposeQuote {
  private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

  /// inline style Gmail puts on its quote blockquote.
  public static let quoteBlockquoteStyle =
    "margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex"

  /// the line above a quote, in `timeZone` and 24-hour time:
  /// `On Mon, Nov 2, 2026 at 11:50, Maya Chen <maya.chen@gmail.example.com> wrote:`; without a
  /// name the address alone in angle brackets (`On …, <maya@example.com> wrote:`).
  public static func quoteAttribution(
    _ from: Mailbox, date: Int64, timeZone: TimeZone = .current
  ) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let when = Date(timeIntervalSince1970: Double(date) / 1000)
    let parts = calendar.dateComponents(
      [.weekday, .month, .day, .year, .hour, .minute], from: when)
    let weekday = weekdays[(parts.weekday ?? 1) - 1]
    let month = Format.monthAbbreviations[(parts.month ?? 1) - 1]
    let day = "\(weekday), \(month) \(parts.day ?? 1), \(parts.year ?? 1970)"
    let time = "\(Format.zeroPad(parts.hour ?? 0)):\(Format.zeroPad(parts.minute ?? 0))"
    let name = JavaScriptText.trim(from.name)
    let who = name.isEmpty ? "<\(from.email)>" : "\(name) <\(from.email)>"
    return "On \(day) at \(time), \(who) wrote:"
  }

  private static func textLines(_ text: String) -> [String] {
    let trimmed = Format.trimLines(text)
    return trimmed.isEmpty
      ? [] : trimmed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
  }

  /// the quote for the plain-text part.
  ///
  /// the attribution, a blank line, then each line of the original's text (trailing spaces and
  /// leading and trailing blank lines removed) as `> line`, a blank line as `>`. Lines already
  /// quoted gain another level (`> > …`).
  public static func quoteText(_ quote: QuotedMessage, timeZone: TimeZone = .current) -> String {
    let lines = textLines(quote.text).map { line in line.isEmpty ? ">" : "> \(line)" }
    let attribution = quoteAttribution(quote.from, date: quote.date, timeZone: timeZone)
    return lines.isEmpty ? attribution : "\(attribution)\n\n\(lines.joined(separator: "\n"))"
  }

  private static let space = ComposePattern.space
  private static let boundary = ComposePattern.boundary

  // what `quotableHtml` removes: from each opening match to the next closing match after it.
  private static let unquotedSpans: [(opening: ComposePattern, closing: ComposePattern)] = [
    (ComposePattern("<!doctype", ignoreCase: true), ComposePattern(">")),
    (ComposePattern("<!--"), ComposePattern("-->")),
    (
      ComposePattern("<head\(boundary)", ignoreCase: true),
      ComposePattern("</head[\(space)]*>", ignoreCase: true)
    ),
    (
      ComposePattern("<script\(boundary)", ignoreCase: true),
      ComposePattern("</script[\(space)]*>", ignoreCase: true)
    ),
    (ComposePattern("</?(?:html|body)\(boundary)", ignoreCase: true), ComposePattern(">")),
  ]
  private static let bodyStart = ComposePattern("<body\(boundary)", ignoreCase: true)
  private static let bodyEnd = ComposePattern("</body[\(space)]*>", ignoreCase: true)

  // `units` as one string the patterns read without copying it again.
  private static func nsString(_ units: [UInt16]) -> NSString {
    NSString(characters: units, length: units.count)
  }

  // offset of the first `unit` in `units` at or after `start`, or nil.
  private static func index(of unit: UInt16, in units: [UInt16], from start: Int) -> Int? {
    var at = start
    while at < units.count {
      if units[at] == unit { return at }
      at += 1
    }
    return nil
  }

  // `units` without each span from a match of `opening` to the next match of `closing` after it,
  // as replacing `opening[\s\S]*?closing` would give, in linear time: once one span has no end, no
  // later one has either.
  private static func removeSpans(
    _ units: [UInt16], _ opening: ComposePattern, _ closing: ComposePattern
  ) -> [UInt16] {
    let string = nsString(units)
    var kept: [UInt16] = []
    var from = 0
    var start = opening.firstMatch(in: string, from: 0)
    while let open = start, let close = closing.firstMatch(in: string, from: open.end) {
      kept.append(contentsOf: units[from..<open.start])
      from = close.end
      start = opening.firstMatch(in: string, from: from)
    }
    kept.append(contentsOf: units[from...])
    return kept
  }

  /// the original's HTML as it goes inside the quote.
  ///
  /// the inside of `<body>` when there is one, with the doctype, `<head>`, comments, scripts and
  /// `<html>`/`<body>` tags removed. Styles inside the body stay. Takes time linear in the length
  /// of `html`.
  public static func quotableHtml(_ html: String) -> String {
    let units = Array(html.utf16)
    let string = nsString(units)
    var inner = units
    if let body = bodyStart.firstMatch(in: string, from: 0),
      let tagEnd = index(of: greater, in: units, from: body.start)
    {
      let end = bodyEnd.firstMatch(in: string, from: tagEnd + 1)?.start ?? units.count
      inner = Array(units[(tagEnd + 1)..<end])
    }
    for (opening, closing) in unquotedSpans {
      inner = removeSpans(inner, opening, closing)
    }
    return JavaScriptText.trim(JavaScriptText.string(inner))
  }

  private static let contentIdUrl = ComposePattern(
    "\(boundary)cid:([^\"'\(space))>;]+)", ignoreCase: true)

  /// the Content-IDs a quoted original's HTML refers to as `cid:` URLs, in order of first use, each
  /// once.
  ///
  /// the reply must attach those inline parts of the original again (``ComposeInput/inlineImages``,
  /// same Content-ID) or they show broken. Looks only at what ``quotableHtml(_:)`` keeps; a `cid:`
  /// URL ends at a quote, whitespace, `)`, `>` or `;`, and is percent-decoded (RFC 2392; kept as is
  /// when that fails). Empty for nil.
  public static func quotedContentIds(_ html: String?) -> [String] {
    guard let html else { return [] }
    var ids: [String] = []
    for match in contentIdUrl.matches(quotableHtml(html)) {
      let raw = match.group(1) ?? ""
      let id = PercentDecoding.strict(raw) ?? raw
      if !id.isEmpty && !ids.contains(id) { ids.append(id) }
    }
    return ids
  }

  // plain text as HTML for a quote: escaped, lines joined by `<br>`, in `<div dir="auto">`.
  private static func textAsHtml(_ text: String) -> String {
    "<div dir=\"auto\">\(textLines(text).map(Format.escapeHtml).joined(separator: "<br>"))</div>"
  }

  /// the quote for the HTML part, in Gmail's markup so Gmail (and clients that know it) fold it
  /// away: `<div class="gmail_quote gmail_quote_container">` holding
  /// `<div dir="ltr" class="gmail_attr">` with the attribution and `<br>`, then
  /// `<blockquote class="gmail_quote" style="…">` holding the original (``quotableHtml(_:)`` of
  /// its HTML, or its text as HTML).
  public static func quoteHtml(_ quote: QuotedMessage, timeZone: TimeZone = .current) -> String {
    let inner = quote.html.map(quotableHtml) ?? textAsHtml(quote.text)
    let attribution = quoteAttribution(quote.from, date: quote.date, timeZone: timeZone)
    return "<div class=\"gmail_quote gmail_quote_container\">"
      + "<div dir=\"ltr\" class=\"gmail_attr\">\(Format.escapeHtml(attribution))<br></div>"
      + "<blockquote class=\"gmail_quote\" style=\"\(quoteBlockquoteStyle)\">\(inner)</blockquote>"
      + "</div>"
  }

  private static let originalMessage = ComposePattern(
    "^-{2,}[\(space)]*Original Message[\(space)]*-{2,}\\z", ignoreCase: true)
  private static let onPrefix = ComposePattern("^On[\(space)]")
  private static let trailingSpace = ComposePattern("[\(space)]+\\z")

  /// find the quote trailing a plain-text body.
  ///
  /// A quote is the last run of lines starting with `>` (blank lines allowed inside), with nothing
  /// but blank lines after it, under an attribution: the nearest non-blank line above it, ending
  /// in `:` and not itself quoted (two lines when the attribution wrapped: the line above starts
  /// with `On ` and this one doesn't). Outlook's `-----Original Message-----` line starts a quote
  /// that runs to the end. The body keeps everything above, trailing blank lines removed. Without
  /// an attribution, or when the body above would be blank, there is no quote.
  public static func splitQuotedText(_ text: String) -> QuoteSplit {
    let lines = MimeEncoding.normalizeNewlines(text)
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    func lineAt(_ index: Int) -> String {
      index >= 0 && index < lines.count ? lines[index] : ""
    }
    func isBlank(_ index: Int) -> Bool { JavaScriptText.trim(lineAt(index)).isEmpty }
    func split(_ index: Int) -> QuoteSplit {
      let body = trailingSpace.replacing(
        lines[0..<index].joined(separator: "\n"), with: "")
      if JavaScriptText.trim(body).isEmpty {
        return QuoteSplit(body: text, quote: nil)
      } else {
        return QuoteSplit(
          body: body,
          quote: trailingSpace.replacing(lines[index...].joined(separator: "\n"), with: ""))
      }
    }

    if let outlook = lines.firstIndex(where: { line in
      originalMessage.test(JavaScriptText.trim(line))
    }) {
      return split(outlook)
    }

    var end = lines.count - 1
    while end >= 0 && isBlank(end) { end -= 1 }
    var start = end + 1
    var index = end
    while index >= 0 {
      let line = lines[index]
      if JavaScriptText.startsWith(line, ">") {
        start = index
      } else if !JavaScriptText.trim(line).isEmpty {
        break
      }
      index -= 1
    }
    if start > end { return QuoteSplit(body: text, quote: nil) }

    var attribution = start - 1
    while attribution >= 0 && isBlank(attribution) { attribution -= 1 }
    let line = JavaScriptText.trim(lineAt(attribution))
    if attribution < 0 || !JavaScriptText.endsWith(line, ":") {
      return QuoteSplit(body: text, quote: nil)
    }
    let above = JavaScriptText.trim(lineAt(attribution - 1))
    if !onPrefix.test(line) && onPrefix.test(above) { attribution -= 1 }
    return split(attribution)
  }

  // quote markers, each tried at an opening div or blockquote tag.
  private static let quoteMarkerPatterns = [
    "<(div|blockquote)\(boundary)[^>]*\(boundary)class[\(space)]*=[\(space)]*[\"'][^\"']*"
      + "\(boundary)gmail_quote(?:_container)?\(boundary)[^>]*>",
    "<(blockquote)\(boundary)[^>]*\(boundary)type[\(space)]*=[\(space)]*[\"']?cite"
      + "\(boundary)[^>]*>",
    "<(div)\(boundary)[^>]*\(boundary)class[\(space)]*=[\(space)]*[\"'][^\"']*"
      + "\(boundary)(?:moz-cite-prefix|yahoo_quoted)\(boundary)[^>]*>",
    "<(div)\(boundary)[^>]*\(boundary)id[\(space)]*=[\(space)]*[\"']?"
      + "(?:divRplyFwdMsg|appendonsend)\(boundary)[^>]*>",
  ].map { pattern in ComposePattern(pattern, ignoreCase: true) }
  private static let outlookMarker = ComposePattern("divRplyFwdMsg|appendonsend", ignoreCase: true)
  // a div or blockquote tag, `/` captured on a closing tag.
  private static let elementTag = ComposePattern(
    "<(/?)(div|blockquote)\(boundary)", ignoreCase: true)
  private static let rawTextTag = ComposePattern("<(style|script)\(boundary)", ignoreCase: true)
  private static let rawTextEnds: [String: ComposePattern] = [
    "style": ComposePattern("</style[\(space)]*>", ignoreCase: true),
    "script": ComposePattern("</script[\(space)]*>", ignoreCase: true),
  ]
  private static let spaceEntity = ComposePattern("&nbsp;|&#160;", ignoreCase: true)
  private static let less = UInt16(UInt8(ascii: "<"))
  private static let greater = UInt16(UInt8(ascii: ">"))
  private static let ampersand = UInt16(UInt8(ascii: "&"))

  private struct QuoteMarker {
    // offset of the opening tag.
    let start: Int
    // whether the quote runs to the end of the body whatever follows (Outlook).
    let toEnd: Bool
    // offset just past the tag closing the element, or the end of the body.
    var end: Int
  }

  // read a body's quote markers in order, and the count of visible characters before each offset
  // (one entry past the end), in one linear pass. A tag runs from `<` to the next `>`; `<style>`
  // and `<script>` elements, tags, `&nbsp;` and whitespace are invisible. An element ends at its
  // matching close tag, counting nested tags of the same name.
  private static func outlineHtml(
    _ units: [UInt16], _ string: NSString
  ) -> (markers: [QuoteMarker], visibleBefore: [Int32]) {
    var markers: [QuoteMarker] = []
    var visibleBefore = [Int32](repeating: 0, count: units.count + 1)
    // per element name, the open elements: a marker's index in `markers`, or -1.
    var open: [String: [Int]] = ["div": [], "blockquote": []]
    // once a raw-text element has no end, none later has one either.
    var unclosed = Set<String>()
    var visible: Int32 = 0
    var index = 0
    // past the last `>`, no `<` starts a tag.
    let lastTagEnd = units.lastIndex(of: greater) ?? -1
    func skip(to end: Int) {
      for at in (index + 1)...end { visibleBefore[at] = visible }
      index = end
    }
    while index < units.count {
      let unit = units[index]
      if unit == less && index < lastTagEnd {
        let tagEnd = (Self.index(of: greater, in: units, from: index) ?? lastTagEnd) + 1
        if let rawName = rawTextTag.match(at: index, in: string)?.group(1)?.lowercased(),
          !unclosed.contains(rawName), let ends = rawTextEnds[rawName]
        {
          if let end = ends.firstMatch(in: string, from: index + rawName.utf16.count + 1) {
            skip(to: end.end)
            continue
          }
          unclosed.insert(rawName)
        }
        if let element = elementTag.match(at: index, in: string),
          let name = element.group(2)?.lowercased()
        {
          if element.group(1) == "/" {
            if let closed = open[name]?.popLast(), closed >= 0 { markers[closed].end = tagEnd }
          } else if let marker = quoteMarkerPatterns.lazy.compactMap({ pattern in
            pattern.match(at: index, in: string)
          }).first {
            open[name, default: []].append(markers.count)
            markers.append(
              QuoteMarker(start: index, toEnd: outlookMarker.test(marker.text), end: units.count))
          } else {
            open[name, default: []].append(-1)
          }
        }
        skip(to: tagEnd)
        continue
      }
      if unit == ampersand && spaceEntity.match(at: index, in: string) != nil {
        skip(to: index + 6)
        continue
      }
      if !JavaScriptText.isWhitespace(UInt32(unit)) { visible += 1 }
      index += 1
      visibleBefore[index] = visible
    }
    return (markers, visibleBefore)
  }

  /// find the quote trailing an HTML body, by the markup mail clients put around one.
  ///
  /// Gmail's `gmail_quote` (or `gmail_quote_container`) div or blockquote, Apple Mail's and
  /// Thunderbird's `<blockquote type="cite">`, Thunderbird's `moz-cite-prefix` and Yahoo's
  /// `yahoo_quoted` divs, and Outlook's `divRplyFwdMsg` / `appendonsend` divs. The quote starts at
  /// the first such element after which every bit of visible text lies inside other such elements
  /// (so Apple Mail's separate attribution blockquote goes with the quote, while an inline reply's
  /// interleaved answers stop it); Outlook's markers start a quote that runs to the end whatever
  /// follows.
  ///
  /// The split is plain string slicing at the element's opening tag, so either half may hold
  /// unbalanced tags; render each through the HTML sanitizer, which balances them. When the body
  /// before would have no visible text, there is no quote. Either way the body ends at its last
  /// visible content (``trimTrailingBlankHtml(_:)``), so the line break mail puts before a quote
  /// doesn't show as a blank line. Takes time about linear in the body's length, whatever it
  /// holds.
  public static func splitQuotedHtml(_ html: String) -> QuoteSplit {
    let units = Array(html.utf16)
    let string = nsString(units)
    let (markers, visibleBefore) = outlineHtml(units, string)
    func hasVisible(_ from: Int, _ to: Int) -> Bool { visibleBefore[to] > visibleBefore[from] }
    // the first marker starting at or after `position`.
    func markerFrom(_ position: Int) -> Int {
      var low = 0
      var high = markers.count
      while low < high {
        let middle = (low + high) / 2
        if markers[middle].start < position { low = middle + 1 } else { high = middle }
      }
      return low
    }
    // whether only quotes follow a marker's element. The walk from one marker reaches the next
    // marker after it and then goes on exactly as that marker's own walk does, so answers are
    // shared.
    var quotesOnly = [Bool?](repeating: nil, count: markers.count)
    func onlyQuotesAfter(_ index: Int) -> Bool {
      var chain: [Int] = []
      var current = index
      var answer: Bool? = nil
      while answer == nil {
        if let known = quotesOnly[current] {
          answer = known
          break
        }
        chain.append(current)
        let cursor = markers[current].end
        let next = markerFrom(cursor)
        if next >= markers.count {
          answer = !hasVisible(cursor, units.count)
        } else if hasVisible(cursor, markers[next].start) {
          answer = false
        } else if markers[next].toEnd {
          answer = true
        } else {
          current = next
        }
      }
      let result = answer ?? false
      for visited in chain { quotesOnly[visited] = result }
      return result
    }
    for (index, marker) in markers.enumerated() {
      if !marker.toEnd && !onlyQuotesAfter(index) { continue }
      if hasVisible(0, marker.start) {
        return QuoteSplit(
          body: trimTrailingBlankHtml(JavaScriptText.string(units[0..<marker.start])),
          quote: JavaScriptText.string(units[marker.start...]))
      } else {
        return QuoteSplit(body: trimTrailingBlankHtml(html), quote: nil)
      }
    }
    return QuoteSplit(body: trimTrailingBlankHtml(html), quote: nil)
  }

  // elements that are blank when they hold nothing visible, unless sized or colored by attributes.
  private static let blankElements: Set<String> = [
    "div", "p", "span", "font", "b", "i", "u", "strong", "em",
  ]
  // tags read at an offset; each counts only when it ends where the tag being read does.
  private static let openingTag = ComposePattern(
    "<([a-z]+)\(boundary)(?:[^>]*?[\(space)](style|height|bgcolor|background)[\(space)]*=)?"
      + "[^>]*>", ignoreCase: true)
  private static let closingTag = ComposePattern("</([a-z]+)[\(space)]*>", ignoreCase: true)
  private static let lineBreak = ComposePattern("<br\(boundary)[^>]*>", ignoreCase: true)
  // each six characters long.
  private static let spaceEntityBefore = ComposePattern("&nbsp;|&#160;|&#xa0;", ignoreCase: true)

  // `pattern` matched in `string` exactly from `start` to `end`, or nil.
  private static func tagAt(
    _ pattern: ComposePattern, _ string: NSString, _ start: Int, _ end: Int
  ) -> ComposeMatch? {
    pattern.match(at: start, in: string).flatMap { match in match.end == end ? match : nil }
  }

  // whether `string` from `start` to `end` opens a blank element named `name` (any such name when
  // nil).
  private static func opensBlank(
    _ string: NSString, _ start: Int, _ end: Int, _ name: String? = nil
  ) -> Bool {
    guard let match = tagAt(openingTag, string, start, end),
      let tagName = match.group(1)?.lowercased()
    else { return false }
    return blankElements.contains(tagName) && (name == nil || tagName == name)
      && match.group(2) == nil
  }

  // where `units` up to `end` stops once trailing blanks are cut. Walks back without recursion:
  // each closed blank element entered is a frame holding its name and where the cut stood before
  // it, and inside one only line breaks, blanks and closed blank elements are cut, not opening
  // tags.
  private static func blankStart(_ units: [UInt16], _ string: NSString, _ end: Int) -> Int {
    // the tag ending at `at`: offset of the last `<` before it, or nil.
    func tagStart(endingAt at: Int) -> Int? {
      if at > 0, units[at - 1] == greater {
        return units[0..<(at - 1)].lastIndex(of: less)
      } else {
        return nil
      }
    }
    var frames: [(name: String, cut: Int)] = []
    var cut = end
    while true {
      while true {
        while cut > 0 && JavaScriptText.isWhitespace(UInt32(units[cut - 1])) { cut -= 1 }
        if cut < 6 || tagAt(spaceEntityBefore, string, cut - 6, cut) == nil { break }
        cut -= 6
      }
      var reached = cut
      if let start = tagStart(endingAt: cut) {
        if tagAt(lineBreak, string, start, cut) != nil
          || (frames.isEmpty && opensBlank(string, start, cut))
        {
          cut = start
          continue
        }
        if let closing = tagAt(closingTag, string, start, cut)?.group(1)?.lowercased(),
          blankElements.contains(closing)
        {
          frames.append((closing, cut))
          cut = start
          continue
        }
      }
      // the innermost element entered is cut whole when its opening tag ends at the blanks before
      // its closing tag; otherwise everything is kept from where the cut stood before it.
      while true {
        guard let frame = frames.popLast() else { return reached }
        if let openStart = tagStart(endingAt: reached),
          opensBlank(string, openStart, reached, frame.name)
        {
          cut = openStart
          break
        }
        reached = frame.cut
      }
    }
  }

  /// HTML without the blank lines at its end.
  ///
  /// trailing whitespace, `&nbsp;`, `<br>`s, and `div`, `p`, `span`, `font`, `b`, `i`, `u`,
  /// `strong` and `em` elements holding only those, left open or closed. An element with a `style`,
  /// `height`, `bgcolor` or `background` attribute counts as drawn and stays.
  public static func trimTrailingBlankHtml(_ html: String) -> String {
    let units = Array(html.utf16)
    return JavaScriptText.string(units[0..<blankStart(units, nsString(units), units.count)])
  }
}
