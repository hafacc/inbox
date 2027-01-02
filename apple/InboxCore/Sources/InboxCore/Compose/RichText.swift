import Foundation

/// an inline style of the composer's rich text, in the order runs list them and HTML nests them,
/// outermost first.
public enum RichMark: String, Sendable, Hashable, Codable, CaseIterable {
  /// bold, `*text*`.
  case bold
  /// italic, `_text_`.
  case italic
  /// struck through, `~~text~~`.
  case strike
  /// inline code, `` `text` ``.
  case code
}

/// a stretch of rich text with one set of styles.
public struct RichRun: Sendable, Hashable, Codable {
  /// the text.
  public let text: String
  /// its styles in ``RichMark`` order; empty for none; code text has no other style.
  public let marks: [RichMark]
  /// the link it is part of.
  public let href: String?

  /// make a run.
  public init(text: String, marks: [RichMark] = [], href: String? = nil) {
    self.text = text
    self.marks = marks
    self.href = href
  }

  private enum CodingKeys: String, CodingKey {
    case text, marks, href
  }

  /// read a run, `marks` and `href` optional.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    text = try container.decode(String.self, forKey: .text)
    marks = try container.decodeIfPresent([RichMark].self, forKey: .marks) ?? []
    href = try container.decodeIfPresent(String.self, forKey: .href)
  }

  /// write a run, leaving out empty `marks` and a missing `href`.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(text, forKey: .text)
    if !marks.isEmpty { try container.encode(marks, forKey: .marks) }
    try container.encodeIfPresent(href, forKey: .href)
  }
}

/// one line of the composer: a paragraph, heading, list item or quote line, or a whole code block.
public enum RichBlock: Sendable, Hashable, Codable {
  /// a plain paragraph.
  case paragraph(runs: [RichRun])
  /// a heading, level 1 to 6.
  case heading(level: Int, runs: [RichRun])
  /// a bulleted list item.
  case bullet(runs: [RichRun])
  /// a numbered list item.
  case ordered(number: Int, runs: [RichRun])
  /// a quoted line.
  case quote(runs: [RichRun])
  /// a code block, its lines joined with LF.
  case code(text: String)

  /// the block's runs; empty for a code block.
  public var runs: [RichRun] {
    switch self {
    case .paragraph(let runs), .heading(_, let runs), .bullet(let runs), .ordered(_, let runs),
      .quote(let runs):
      runs
    case .code: []
    }
  }

  private enum CodingKeys: String, CodingKey {
    case kind, level, number, runs, text
  }

  /// read a block as the fixtures write it, by `kind`.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "paragraph":
      self = .paragraph(runs: try container.decode([RichRun].self, forKey: .runs))
    case "heading":
      self = .heading(
        level: try container.decode(Int.self, forKey: .level),
        runs: try container.decode([RichRun].self, forKey: .runs))
    case "bullet":
      self = .bullet(runs: try container.decode([RichRun].self, forKey: .runs))
    case "ordered":
      self = .ordered(
        number: try container.decode(Int.self, forKey: .number),
        runs: try container.decode([RichRun].self, forKey: .runs))
    case "quote":
      self = .quote(runs: try container.decode([RichRun].self, forKey: .runs))
    case "code":
      self = .code(text: try container.decode(String.self, forKey: .text))
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: container, debugDescription: "unknown block kind \(kind)")
    }
  }

  /// write a block as the fixtures do, with its `kind`.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .paragraph(let runs):
      try container.encode("paragraph", forKey: .kind)
      try container.encode(runs, forKey: .runs)
    case .heading(let level, let runs):
      try container.encode("heading", forKey: .kind)
      try container.encode(level, forKey: .level)
      try container.encode(runs, forKey: .runs)
    case .bullet(let runs):
      try container.encode("bullet", forKey: .kind)
      try container.encode(runs, forKey: .runs)
    case .ordered(let number, let runs):
      try container.encode("ordered", forKey: .kind)
      try container.encode(number, forKey: .number)
      try container.encode(runs, forKey: .runs)
    case .quote(let runs):
      try container.encode("quote", forKey: .kind)
      try container.encode(runs, forKey: .runs)
    case .code(let text):
      try container.encode("code", forKey: .kind)
      try container.encode(text, forKey: .text)
    }
  }
}

/// the composer's rich text as both editors hand it over, and the two forms a message is sent in:
/// HTML and markdown with this app's markers (`*bold*`, `_italic_`) (`shared/src/compose/rich.ts`).
public enum RichText {
  /// inline styles in the order runs list them and HTML nests them, outermost first.
  public static let richMarks = RichMark.allCases

  /// runs with empty ones dropped, neighbors of the same style joined, marks in order, code alone.
  public static func normalizeRuns(_ runs: [RichRun]) -> [RichRun] {
    var out: [RichRun] = []
    for run in runs {
      if run.text.isEmpty { continue }
      let marks: [RichMark] =
        run.marks.contains(.code)
        ? [.code] : RichMark.allCases.filter { mark in run.marks.contains(mark) }
      let href = marks.contains(.code) ? nil : run.href
      if let last = out.last, last.href == href, last.marks == marks {
        out[out.count - 1] = RichRun(text: last.text + run.text, marks: marks, href: href)
      } else {
        out.append(RichRun(text: run.text, marks: marks, href: href))
      }
    }
    return out
  }

  private struct Literal {
    let start: Int
    let end: Int
    var code: String? = nil
    var link: (text: String, href: String)? = nil
    // a bare web address, whose markers style nothing.
    var bare = false
  }

  private struct Span {
    let start: Int
    let end: Int
  }

  private static let backtick = UInt16(UInt8(ascii: "`"))
  private static let openBracket = UInt16(UInt8(ascii: "["))
  private static let bang = UInt16(UInt8(ascii: "!"))
  private static let letterA = UInt16(UInt8(ascii: "a"))

  // a link target: no spaces, parentheses only in balanced pairs one deep, as runsToMarkdown
  // writes it.
  private static let linkTargetPattern =
    "(?:[^\(ComposePattern.space)()]|\\([^\(ComposePattern.space)()]*\\))+"
  private static let link = ComposePattern(
    "^\\[([^\\]\\n]+)\\]\\((\(linkTargetPattern))\\)")
  private static let wholeLinkTarget = ComposePattern("^\(linkTargetPattern)\\z")

  private static func overlaps(_ start: Int, _ end: Int, _ others: [Span]) -> Bool {
    others.contains { other in other.start < end && start < other.end }
  }

  // a line's literals; `bare` adds its bare web addresses as links to themselves.
  private static func literals(_ line: String, bare: Bool) -> [Literal] {
    let units = Array(line.utf16)
    var found: [Literal] = []
    var index = 0
    while index < units.count {
      let unit = units[index]
      if unit == backtick {
        if let close = units[(index + 1)...].firstIndex(of: backtick), close > index + 1 {
          found.append(
            Literal(
              start: index, end: close + 1,
              code: JavaScriptText.string(units[(index + 1)..<close])))
          index = close + 1
          continue
        }
      } else if unit == openBracket && (index == 0 || units[index - 1] != bang) {
        let rest = JavaScriptText.string(units[index...])
        // a link to anything but a web or mail address stays as typed.
        if let match = link.firstMatch(rest), let target = match.group(2),
          let href = WebLinks.safeHref(target), let text = match.group(1)
        {
          let length = match.end
          found.append(Literal(start: index, end: index + length, link: (text, href)))
          index += length
          continue
        }
      }
      index += 1
    }
    if bare {
      // bare web addresses outside those (and outside inline images) are links to themselves.
      for span in MarkdownSpans.markdownSpans(line) where span.kind == .url {
        if found.contains(where: { each in each.start < span.end && span.start < each.end }) {
          continue
        }
        let text = JavaScriptText.string(units[span.start..<span.end])
        guard let href = WebLinks.linkAddress(text) else { continue }
        found.append(Literal(start: span.start, end: span.end, link: (text, href), bare: true))
      }
    }
    return found.sorted { first, second in first.start < second.start }
  }

  private static let strike = ComposePattern(
    "~~(?=[^\(ComposePattern.space)~])((?:(?!~~)[^\\n])*?[^\(ComposePattern.space)~])~~")

  private static func masked(_ units: [UInt16], _ spans: [(start: Int, end: Int)]) -> [UInt16] {
    var masked = units
    for span in spans {
      masked.replaceSubrange(
        span.start..<span.end, with: repeatElement(letterA, count: span.end - span.start))
    }
    return masked
  }

  /// one line's runs: `` `code` ``, `[text](url)` (only to an http, https or mailto address), and
  /// with `bare` its bare web addresses as links, `~~strike~~`, then latr's `*bold*` and
  /// `_italic_`.
  public static func parseRuns(_ line: String, links: Bool = true, bare: Bool = true)
    -> [RichRun]
  {
    let units = Array(line.utf16)
    let found =
      links
      ? literals(line, bare: bare)
      : literals(line, bare: false).filter { literal in literal.code != nil }
    let maskedText = JavaScriptText.string(
      masked(units, found.map { literal in (literal.start, literal.end) }))
    var markers = Set<Int>()
    var ranges: [(start: Int, end: Int, mark: RichMark)] = []
    for match in strike.matches(maskedText) {
      ranges.append((match.start, match.end, .strike))
      for at in [match.start, match.start + 1, match.end - 2, match.end - 1] {
        markers.insert(at)
      }
    }
    for span in MarkdownSpans.markdownSpans(maskedText) {
      switch span.kind {
      case .bold: ranges.append((span.start, span.end, .bold))
      case .italic: ranges.append((span.start, span.end, .italic))
      case .marker: markers.insert(span.start)
      default: break
      }
    }
    func marksAt(_ at: Int) -> [RichMark] {
      ranges.filter { range in range.start <= at && at < range.end }.map { range in range.mark }
    }
    var runs: [RichRun] = []
    var index = 0
    while index < units.count {
      let literal = found.first { each in each.start == index }
      if let literal, let code = literal.code {
        runs.append(RichRun(text: code, marks: [.code]))
        index = literal.end
      } else if let literal, let link = literal.link, literal.bare {
        runs.append(RichRun(text: link.text, marks: marksAt(index), href: link.href))
        index = literal.end
      } else if let literal, let link = literal.link {
        let outer = marksAt(index)
        for run in parseRuns(link.text, links: false) {
          runs.append(RichRun(text: run.text, marks: outer + run.marks, href: link.href))
        }
        index = literal.end
      } else {
        // a surrogate pair stays whole; its halves always share their styles.
        let width =
          (0xD800...0xDBFF).contains(units[index]) && index + 1 < units.count
            && (0xDC00...0xDFFF).contains(units[index + 1]) ? 2 : 1
        if !markers.contains(index) {
          runs.append(
            RichRun(
              text: JavaScriptText.string(units[index..<(index + width)]), marks: marksAt(index)))
        }
        index += width
      }
    }
    return normalizeRuns(runs)
  }

  private static func isFence(_ line: String) -> Bool {
    JavaScriptText.startsWith(line, "```")
  }

  // whether text holds a character JavaScript's `.` doesn't match (LF is already split off).
  private static func hasLineBreak(_ units: ArraySlice<UInt16>) -> Bool {
    units.contains { unit in unit == 0x0D || unit == 0x2028 || unit == 0x2029 }
  }

  private static let hash = UInt16(UInt8(ascii: "#"))
  private static let spaceUnit = UInt16(UInt8(ascii: " "))
  private static let greater = UInt16(UInt8(ascii: ">"))
  private static let dot = UInt16(UInt8(ascii: "."))
  private static let bulletMarkers = Set("-*+".utf16)

  private static func isAsciiDigit(_ unit: UInt16) -> Bool {
    (0x30...0x39).contains(unit)
  }

  private static func block(_ line: String, bareLinks: Bool) -> RichBlock {
    let units = Array(line.utf16)
    func rest(_ from: Int) -> String? {
      from <= units.count && !hasLineBreak(units[from...])
        ? JavaScriptText.string(units[from...]) : nil
    }
    let hashes = units.prefix { unit in unit == hash }.count
    if (1...6).contains(hashes), hashes < units.count, units[hashes] == spaceUnit,
      let text = rest(hashes + 1)
    {
      return .heading(level: hashes, runs: parseRuns(text, bare: bareLinks))
    }
    if units.count >= 2, bulletMarkers.contains(units[0]), units[1] == spaceUnit,
      let text = rest(2)
    {
      return .bullet(runs: parseRuns(text, bare: bareLinks))
    }
    let digits = units.prefix(while: isAsciiDigit).count
    if (1...9).contains(digits), digits + 1 < units.count, units[digits] == dot,
      units[digits + 1] == spaceUnit, let text = rest(digits + 2),
      let number = Int(JavaScriptText.string(units[0..<digits]))
    {
      return .ordered(number: number, runs: parseRuns(text, bare: bareLinks))
    }
    if units.first == greater {
      if units.count == 1 {
        return .quote(runs: parseRuns("", bare: bareLinks))
      } else if units[1] == spaceUnit, let text = rest(2) {
        return .quote(runs: parseRuns(text, bare: bareLinks))
      }
    }
    return .paragraph(runs: parseRuns(line, bare: bareLinks))
  }

  /// this app's markdown as rich text, a block per line (a code block per fenced stretch).
  ///
  /// With `bareLinks` (markdown typed elsewhere: a signature, a shared text) a bare web address is
  /// a link to itself; without it (markdown the composer wrote, which writes every link out) only a
  /// `[text](url)` is, so an address the user took a link off stays plain.
  public static func markdownToRich(_ markdown: String, bareLinks: Bool = true) -> [RichBlock] {
    let lines = ComposePattern("\\r\\n?").replacing(markdown, with: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var blocks: [RichBlock] = []
    var index = 0
    while index < lines.count {
      let line = lines[index]
      if isFence(line) {
        var body: [String] = []
        index += 1
        while index < lines.count && JavaScriptText.trim(lines[index]) != "```" {
          body.append(lines[index])
          index += 1
        }
        blocks.append(.code(text: body.joined(separator: "\n")))
      } else {
        blocks.append(block(line, bareLinks: bareLinks))
      }
      index += 1
    }
    return blocks
  }

  private static func markerOf(_ mark: RichMark) -> String {
    switch mark {
    case .bold: "*"
    case .italic: "_"
    case .strike: "~~"
    case .code: "`"
    }
  }

  // runs without links as markdown: each style's stretches wrapped in its markers, spaces at a
  // stretch's ends left outside them.
  private static func styledMarkdown(_ runs: ArraySlice<RichRun>) -> String {
    let pieces = runs.map { run in
      run.marks.contains(.code) ? Array("`\(run.text)`".utf16) : Array(run.text.utf16)
    }
    var starts: [Int] = []
    var length = 0
    for piece in pieces {
      starts.append(length)
      length += piece.count
    }
    let text = pieces.flatMap { piece in piece }
    var opens: [Int: [String]] = [:]
    var closes: [Int: [String]] = [:]
    for mark in [RichMark.bold, .italic, .strike] {
      var rangeStart: Int? = nil
      func finish(_ end: Int) {
        guard let begin = rangeStart else { return }
        var start = begin
        var stop = end
        while start < stop && JavaScriptText.isWhitespace(UInt32(text[start])) { start += 1 }
        while stop > start && JavaScriptText.isWhitespace(UInt32(text[stop - 1])) { stop -= 1 }
        if stop > start {
          opens[start, default: []].append(markerOf(mark))
          closes[stop] = [markerOf(mark)] + (closes[stop] ?? [])
        }
        rangeStart = nil
      }
      for (offset, run) in runs.enumerated() {
        if run.marks.contains(mark) {
          if rangeStart == nil { rangeStart = starts[offset] }
        } else {
          finish(starts[offset])
        }
      }
      finish(length)
    }
    var out: [UInt16] = []
    for index in 0...text.count {
      out += (closes[index] ?? []).joined().utf16
      out += (opens[index] ?? []).joined().utf16
      if index < text.count { out.append(text[index]) }
    }
    return JavaScriptText.string(out)
  }

  // `encodeURIComponent` of one character.
  private static func uriEncoded(_ scalar: Unicode.Scalar) -> String {
    String(scalar).utf8.map { byte in String(format: "%%%02X", byte) }.joined()
  }

  // a link's address as a markdown link target: whitespace percent-encoded, and parentheses too
  // unless balanced one deep.
  static func linkTarget(_ href: String) -> String {
    var spaced = ""
    for scalar in href.unicodeScalars {
      if JavaScriptText.isWhitespace(scalar) {
        spaced += uriEncoded(scalar)
      } else {
        spaced.unicodeScalars.append(scalar)
      }
    }
    if wholeLinkTarget.test(spaced) {
      return spaced
    } else {
      return spaced.replacingOccurrences(of: "(", with: "%28")
        .replacingOccurrences(of: ")", with: "%29")
    }
  }

  /// one line's runs as markdown, every link written out as `[text](url)`, so the composer reading
  /// it back (``markdownToRich(_:bareLinks:)`` without bare links) has the same links and no
  /// others.
  public static func runsToMarkdown(_ runs: [RichRun]) -> String {
    var out = ""
    var index = 0
    while index < runs.count {
      let href = runs[index].href
      var end = index + 1
      while end < runs.count && runs[end].href == href { end += 1 }
      let inner = styledMarkdown(runs[index..<end])
      if let href {
        out += "[\(inner)](\(linkTarget(href)))"
      } else {
        out += inner
      }
      index = end
    }
    return out
  }

  /// rich text as this app's markdown, the message's plain-text part: a line per block.
  public static func richToMarkdown(_ blocks: [RichBlock]) -> String {
    blocks.map { block in
      switch block {
      case .paragraph(let runs): runsToMarkdown(runs)
      case .heading(let level, let runs):
        "\(String(repeating: "#", count: level)) \(runsToMarkdown(runs))"
      case .bullet(let runs): "- \(runsToMarkdown(runs))"
      case .ordered(let number, let runs): "\(number). \(runsToMarkdown(runs))"
      case .quote(let runs):
        runsToMarkdown(runs).isEmpty ? ">" : "> \(runsToMarkdown(runs))"
      case .code(let text): "```\n\(text)\n```"
      }
    }.joined(separator: "\n")
  }

  private static let imageParts = ComposePattern(
    "^!\\[([^\\]]*)\\]\\(cid:([^)]*)\\)\\z", ignoreCase: true)

  private static func tag(_ mark: RichMark) -> String {
    switch mark {
    case .bold: "b"
    case .italic: "i"
    case .strike: "s"
    case .code: "code"
    }
  }

  // plain text as HTML: escaped, `![alt](cid:id)` as an image. A web address in it is no link: the
  // runs' links are already marked.
  private static func textHtml(_ text: String) -> String {
    let units = Array(text.utf16)
    var html = ""
    var at = 0
    for span in MarkdownSpans.markdownSpans(text) where span.kind == .image && span.start >= at {
      let image = JavaScriptText.string(units[span.start..<span.end])
      guard let parts = imageParts.firstMatch(image) else { continue }
      html += Format.escapeHtml(JavaScriptText.string(units[at..<span.start]))
      html +=
        "<img src=\"cid:\(Format.escapeHtml(parts.group(2) ?? ""))\" "
        + "alt=\"\(Format.escapeHtml(parts.group(1) ?? ""))\">"
      at = span.end
    }
    return html + Format.escapeHtml(JavaScriptText.string(units[at...]))
  }

  /// one line's runs as HTML.
  ///
  /// `<a href>` around each link's runs (only to an http, https or mailto address), then `<b>`,
  /// `<i>`, `<s>` and `<code>` inward. An inline image is an `<img>` whatever its marks or link,
  /// except in code, which shows its markdown as written.
  public static func runsToHtml(_ runs: [RichRun]) -> String {
    var html = ""
    var index = 0
    while index < runs.count {
      let href = runs[index].href
      var inner = ""
      while index < runs.count && runs[index].href == href {
        let run = runs[index]
        var piece =
          run.marks.contains(.code) ? Format.escapeHtml(run.text) : textHtml(run.text)
        for mark in run.marks.reversed() {
          piece = "<\(tag(mark))>\(piece)</\(tag(mark))>"
        }
        inner += piece
        index += 1
      }
      if let href, let safe = WebLinks.safeHref(href) {
        html += "<a href=\"\(Format.escapeHtml(safe))\">\(inner)</a>"
      } else {
        html += inner
      }
    }
    return html
  }

  private static func isBlankParagraph(_ block: RichBlock) -> Bool {
    if case .paragraph(let runs) = block {
      return runs.allSatisfy { run in
        run.text.unicodeScalars.allSatisfy { scalar in scalar == " " || scalar == "\t" }
      }
    } else {
      return false
    }
  }

  private enum ListKind {
    case bullet, ordered, quote
  }

  private static func listKind(_ block: RichBlock) -> ListKind? {
    switch block {
    case .bullet: .bullet
    case .ordered: .ordered
    case .quote: .quote
    default: nil
    }
  }

  /// rich text as the message's HTML.
  ///
  /// Paragraphs are lines joined with `<br>`, as typed; headings are `<h1>`–`<h6>`; neighboring
  /// list items share one `<ul>` or `<ol>` (with `start` when the first isn't 1); neighboring quote
  /// lines one `<blockquote>`, joined with `<br>`; a code block is `<pre><code>`. Blank lines at
  /// the start and end are left out, as the plain-text part leaves them.
  public static func richToHtml(_ all: [RichBlock]) -> String {
    var first = 0
    var last = all.count
    while first < last && isBlankParagraph(all[first]) { first += 1 }
    while last > first && isBlankParagraph(all[last - 1]) { last -= 1 }
    let blocks = Array(all[first..<last])
    var html = ""
    var afterLine = false
    var index = 0
    while index < blocks.count {
      let block = blocks[index]
      if case .paragraph(let runs) = block {
        if afterLine { html += "<br>" }
        html += runsToHtml(runs)
        afterLine = true
        index += 1
        continue
      }
      afterLine = false
      switch block {
      case .heading(let level, let runs):
        html += "<h\(level)>\(runsToHtml(runs))</h\(level)>"
        index += 1
      case .code(let text):
        html += "<pre><code>\(Format.escapeHtml(text))</code></pre>"
        index += 1
      default:
        let kind = listKind(block)
        var group: [RichBlock] = []
        while index < blocks.count && listKind(blocks[index]) == kind {
          group.append(blocks[index])
          index += 1
        }
        let lines = group.map { item in runsToHtml(item.runs) }
        switch kind {
        case .quote:
          html += "<blockquote>\(lines.joined(separator: "<br>"))</blockquote>"
        case .bullet:
          html += "<ul>\(lines.map { line in "<li>\(line)</li>" }.joined())</ul>"
        default:
          var start = ""
          if case .ordered(let number, _) = group[0], number != 1 {
            start = " start=\"\(number)\""
          }
          html += "<ol\(start)>\(lines.map { line in "<li>\(line)</li>" }.joined())</ol>"
        }
      }
    }
    return html
  }

  private static let linkScheme = ComposePattern("^(?:https?://|mailto:)", ignoreCase: true)

  // an address as a link's text is compared with it: no http, https or mailto scheme, no trailing
  // slash, lower case.
  private static func linkKey(_ address: String) -> String {
    var key = Array(linkScheme.replacing(address, with: "").utf16)
    if key.last == UInt16(UInt8(ascii: "/")) { key.removeLast() }
    return JavaScriptText.string(key).lowercased()
  }

  /// whether a link's text is just its address: equal once a scheme (http, https, mailto), a
  /// trailing slash and case are ignored.
  public static func selfNamedLink(_ text: String, _ href: String) -> Bool {
    linkKey(text) == linkKey(href)
  }

  private static let email = ComposePattern(
    "(?<![\(ComposePattern.word).%+-])[\(ComposePattern.word).%+-]+@[A-Za-z0-9-]+"
      + "(?:\\.[A-Za-z0-9-]+)+(?![\(ComposePattern.word)-])")
  private static let image = ComposePattern(
    "!\\[[^\\]\\n]*\\]\\([cC][iI][dD]:[^\(ComposePattern.space)()]+\\)")

  // the web and email addresses in plain text, in order.
  private static func addressSpans(_ text: String) -> [Span] {
    var spans = WebLinks.findWebLinks(text).map { link in Span(start: link.start, end: link.end) }
    for match in email.matches(text) where !overlaps(match.start, match.end, spans) {
      spans.append(Span(start: match.start, end: match.end))
    }
    return spans.sorted { first, second in first.start < second.start }
  }

  // an address in a markdown line: a `[text](url)` link (`href` set) or a bare one (`href` nil).
  private struct LineAddress {
    let start: Int
    let end: Int
    let text: String
    let href: String?
  }

  // a markdown line's links and its bare addresses outside them, inline code and images, in order.
  private static func lineAddresses(_ line: String) -> [LineAddress] {
    let units = Array(line.utf16)
    let found = literals(line, bare: false)
    var hidden = found.map { literal in Span(start: literal.start, end: literal.end) }
    for match in image.matches(line) {
      hidden.append(Span(start: match.start, end: match.end))
    }
    let maskedText = JavaScriptText.string(
      masked(units, hidden.map { span in (span.start, span.end) }))
    var addresses: [LineAddress] = []
    for literal in found {
      if let link = literal.link {
        addresses.append(
          LineAddress(start: literal.start, end: literal.end, text: link.text, href: link.href))
      }
    }
    for span in addressSpans(maskedText) where !overlaps(span.start, span.end, hidden) {
      addresses.append(
        LineAddress(
          start: span.start, end: span.end,
          text: JavaScriptText.string(units[span.start..<span.end]), href: nil))
    }
    return addresses.sorted { first, second in first.start < second.start }
  }

  // markdown with `change` applied to each line outside fenced code blocks.
  private static func mapProseLines(_ markdown: String, _ change: (String) -> String) -> String {
    var fenced = false
    return markdown.split(separator: "\n", omittingEmptySubsequences: false).map { piece in
      let line = String(piece)
      if fenced {
        fenced = JavaScriptText.trim(line) != "```"
        return line
      } else if isFence(line) {
        fenced = true
        return line
      } else {
        return change(line)
      }
    }.joined(separator: "\n")
  }

  /// the composer's markdown as the message's plain-text part.
  ///
  /// each link whose text is just its address (``selfNamedLink(_:_:)``) written as that bare
  /// address, unless the line read back wouldn't find the address there (as when it runs into the
  /// next word); every other link stays `[text](url)`. ``draftLinks(_:html:)`` takes the links back
  /// from the HTML part.
  public static func plainLinks(_ markdown: String) -> String {
    mapProseLines(markdown) { line in
      let units = Array(line.utf16)
      var bare = lineAddresses(line).filter { address in
        if let href = address.href { selfNamedLink(address.text, href) } else { false }
      }
      while true {
        var text: [UInt16] = []
        var at = 0
        var spans: [Span] = []
        for address in bare {
          text += units[at..<address.start]
          let length = address.text.utf16.count
          spans.append(Span(start: text.count, end: text.count + length))
          text += address.text.utf16
          at = address.end
        }
        text += units[at...]
        let joined = JavaScriptText.string(text)
        let found = lineAddresses(joined).filter { address in address.href == nil }
        let kept = bare.indices.filter { index in
          found.contains { address in
            address.start == spans[index].start && address.end == spans[index].end
          }
        }.map { index in bare[index] }
        if kept.count == bare.count { return joined }
        bare = kept
      }
    }
  }

  private static let entity = ComposePattern("&(?:#([0-9]+)|#[xX]([0-9A-Fa-f]+)|([A-Za-z]+));")
  private static let namedEntities: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}",
  ]
  private static let href = ComposePattern(
    "[\(ComposePattern.space)][hH][rR][eE][fF][\(ComposePattern.space)]*=[\(ComposePattern.space)]*"
      + "(?:\"([^\"]*)\"|'([^']*)'|([^\(ComposePattern.space)>]+))")
  private static let lineTags: Set<String> = [
    "br", "p", "div", "li", "ul", "ol", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6",
    "hr", "tr",
  ]

  // HTML text with its character references read.
  static func unescapeHtml(_ text: String) -> String {
    entity.replacing(text) { match in
      if let decimal = match.group(1) {
        if let value = UInt32(decimal), let scalar = Unicode.Scalar(value) {
          return String(scalar)
        } else {
          return match.text
        }
      } else if let hex = match.group(2) {
        if let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) {
          return String(scalar)
        } else {
          return match.text
        }
      } else {
        return namedEntities[(match.group(3) ?? "").lowercased()] ?? match.text
      }
    }
  }

  private static func isAsciiLetter(_ unit: UInt16) -> Bool {
    (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
  }

  // the lower-case tag name of an HTML tag (`<…>`), or nil.
  private static func tagName(_ piece: [UInt16]) -> String? {
    var index = 1
    if index < piece.count && piece[index] == UInt16(UInt8(ascii: "/")) { index += 1 }
    while index < piece.count && JavaScriptText.isWhitespace(UInt32(piece[index])) { index += 1 }
    if index < piece.count, isAsciiLetter(piece[index]) {
      let start = index
      while index < piece.count && (isAsciiLetter(piece[index]) || isAsciiDigit(piece[index])) {
        index += 1
      }
      return JavaScriptText.string(piece[start..<index]).lowercased()
    } else {
      return nil
    }
  }

  // HTML split into tags and text, as `/<[^>]*>|[^<]+/g` finds them.
  private static func htmlPieces(_ html: String) -> [[UInt16]] {
    let units = Array(html.utf16)
    let less = UInt16(UInt8(ascii: "<"))
    var pieces: [[UInt16]] = []
    var index = 0
    while index < units.count {
      if units[index] == less {
        if let close = units[index...].firstIndex(of: greater) {
          pieces.append(Array(units[index...close]))
          index = close + 1
        } else {
          index += 1
        }
      } else {
        let end = units[index...].firstIndex(of: less) ?? units.count
        pieces.append(Array(units[index..<end]))
        index = end
      }
    }
    return pieces
  }

  // each address's appearances in HTML's text, in order, by `linkKey`: the link's address where a
  // link of plain text that is just its address shows it, nil where it shows unlinked. Text in
  // other links and in code doesn't count.
  private static func htmlAddresses(_ html: String) -> [String: [String?]] {
    var visible: [UInt16] = []
    var hidden: [Span] = []
    var linked: [(start: Int, key: String, href: String)] = []
    var anchor: (start: Int, href: String?, plain: Bool)? = nil
    var codeStart = 0
    var codeDepth = 0
    for piece in htmlPieces(html) {
      if piece.first != UInt16(UInt8(ascii: "<")) {
        visible += unescapeHtml(JavaScriptText.string(piece)).utf16
        continue
      }
      guard let name = tagName(piece) else { continue }
      let closing = piece.count > 1 && piece[1] == UInt16(UInt8(ascii: "/"))
      if name == "a" {
        if !closing {
          let match = href.firstMatch(JavaScriptText.string(piece))
          let target = match.map { match in
            unescapeHtml(match.group(1) ?? match.group(2) ?? match.group(3) ?? "")
          }
          anchor = (visible.count, target, true)
        } else if let open = anchor {
          let span = Span(start: open.start, end: visible.count)
          hidden.append(span)
          let text = JavaScriptText.string(visible[span.start..<span.end])
          if open.plain, let target = open.href, let safe = WebLinks.safeHref(target),
            selfNamedLink(text, safe)
          {
            linked.append((span.start, linkKey(text), safe))
          }
          anchor = nil
        }
        continue
      }
      anchor?.plain = false
      if name == "code" || name == "pre" {
        if !closing {
          if codeDepth == 0 { codeStart = visible.count }
          codeDepth += 1
        } else if codeDepth > 0 {
          codeDepth -= 1
          if codeDepth == 0 { hidden.append(Span(start: codeStart, end: visible.count)) }
        }
      }
      if lineTags.contains(name) { visible.append(UInt16(UInt8(ascii: "\n"))) }
    }
    var appearances: [(start: Int, key: String, href: String?)] = linked.map { link in
      (link.start, link.key, link.href)
    }
    let visibleText = JavaScriptText.string(visible)
    for span in addressSpans(visibleText) where !overlaps(span.start, span.end, hidden) {
      appearances.append(
        (span.start, linkKey(JavaScriptText.string(visible[span.start..<span.end])), nil))
    }
    var byKey: [String: [String?]] = [:]
    // stable, as JavaScript's sort is.
    let ordered = appearances.enumerated().sorted { first, second in
      first.element.start != second.element.start
        ? first.element.start < second.element.start : first.offset < second.offset
    }
    for (_, appearance) in ordered {
      byKey[appearance.key, default: []].append(appearance.href)
    }
    return byKey
  }

  /// a reopened draft's markdown (read from its plain-text part, see ``plainLinks(_:)``) with its
  /// links back from its HTML part.
  ///
  /// a bare address becomes `[address](url)` only where the HTML links it, matched by order among
  /// that address's appearances in each, so an address whose link was taken off stays plain. Links
  /// already written out stay as they are.
  public static func draftLinks(_ markdown: String, html: String?) -> String {
    guard let html else { return markdown }
    let inHtml = htmlAddresses(html)
    var seen: [String: Int] = [:]
    return mapProseLines(markdown) { line in
      let units = Array(line.utf16)
      var out: [UInt16] = []
      var at = 0
      for address in lineAddresses(line) {
        if let href = address.href, !selfNamedLink(address.text, href) { continue }
        let key = linkKey(address.text)
        let index = seen[key] ?? 0
        seen[key] = index + 1
        let list = inHtml[key] ?? []
        let href = index < list.count ? list[index] : nil
        if address.href == nil, let href {
          out += units[at..<address.start]
          out += "[\(address.text)](\(linkTarget(href)))".utf16
          at = address.end
        }
      }
      return JavaScriptText.string(out + units[at...])
    }
  }
}
