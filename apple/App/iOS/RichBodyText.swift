import Foundation
import InboxCore

/// the kind of one line of the composer's body, kept on the line's characters.
enum RichLineKind: Hashable, Sendable {
  /// a plain paragraph.
  case paragraph
  /// a heading, level 1 to 6.
  case heading(level: Int)
  /// a bulleted list item.
  case bullet
  /// a numbered list item: its own number when it starts the count again, else one past the last.
  case ordered(start: Int?)
  /// a quoted line.
  case quote
  /// a line of a code block.
  case code

  /// the kind as an attribute value.
  var encoded: String {
    switch self {
    case .paragraph: "p"
    case .heading(let level): "h\(level)"
    case .bullet: "b"
    case .ordered(let start): "o\(start.map(String.init) ?? "")"
    case .quote: "q"
    case .code: "c"
    }
  }

  /// the kind an attribute value names; a paragraph for none.
  init(encoded: String?) {
    guard let encoded, let first = encoded.first else {
      self = .paragraph
      return
    }
    let rest = String(encoded.dropFirst())
    switch first {
    case "h": self = .heading(level: Int(rest) ?? 1)
    case "b": self = .bullet
    case "o": self = .ordered(start: Int(rest))
    case "q": self = .quote
    case "c": self = .code
    default: self = .paragraph
    }
  }

  /// whether Enter on an empty line of this kind ends it.
  var endsOnEmptyEnter: Bool {
    switch self {
    case .bullet, .ordered, .quote: true
    default: false
    }
  }
}

/// inline styles of a stretch of the composer's body.
struct RichMarks: OptionSet, Hashable, Sendable {
  /// the styles as bits.
  let rawValue: Int

  /// bold.
  static let bold = RichMarks(rawValue: 1)
  /// italic.
  static let italic = RichMarks(rawValue: 2)
  /// struck through.
  static let strike = RichMarks(rawValue: 4)
  /// inline code.
  static let code = RichMarks(rawValue: 8)

  /// the styles of a run.
  init(_ marks: [RichMark]) {
    var bits = 0
    for mark in marks {
      bits |= RichMarks(mark).rawValue
    }
    rawValue = bits
  }

  /// the styles from their bits.
  init(rawValue: Int) {
    self.rawValue = rawValue
  }

  /// the style of one mark.
  init(_ mark: RichMark) {
    switch mark {
    case .bold: self = .bold
    case .italic: self = .italic
    case .strike: self = .strike
    case .code: self = .code
    }
  }

  /// the styles as a run lists them.
  var marks: [RichMark] {
    RichMark.allCases.filter { mark in contains(RichMarks(mark)) }
  }
}

/// one line of the body: where its text starts and ends, and whether a line break follows.
struct RichLine: Hashable, Sendable {
  /// where its text starts, in UTF-16 units.
  let start: Int
  /// where its text ends (exclusive), before its line break.
  let end: Int
  /// whether a line break ends it, so it isn't the last line.
  let hasBreak: Bool

  /// how long its text is.
  var length: Int { end - start }
  /// its text's range.
  var range: NSRange { NSRange(location: start, length: end - start) }
  /// its text's and line break's range.
  var fullRange: NSRange { NSRange(location: start, length: end - start + (hasBreak ? 1 : 0)) }
}

/// what text typed at a place takes on: its line's kind, its styles and its link.
struct RichSemantics: Hashable, Sendable {
  /// the line's kind.
  var kind: RichLineKind
  /// the inline styles.
  var marks: RichMarks
  /// the link's address.
  var href: String?
}

/// what the link dialog is for, on which line.
struct RichLinkEdit: Hashable, Sendable {
  /// where that line starts.
  let lineStart: Int
  /// what it is for on that line.
  let request: LinkRequest
}

/// the composer's body as rich text in an attributed string (a text view's storage), with the
/// markdown shortcuts typed into it, as Android's `RichBody` and web's composer have them.
///
/// Each line's kind (``RichLineKind``) is on its characters and its line break, and each
/// character's styles and link on it (``lineKey``, ``marksKey``, ``hrefKey``); an empty last line,
/// which has no characters, keeps its kind in ``trailingKind``. With ``showsImages``, an inline
/// image (`![alt](cid:id)` outside code) is one character, ``imageCharacter``, holding its
/// Content-ID and alt text (``imageKey``, ``imageAltKey``), which the text view draws as the image. The text view reports each change
/// with ``willChange(_:replacement:)`` and ``didChange(selection:)``, which apply the shortcut it
/// completes; ``blocks()`` hands the text back as ``RichBlock``s. How it looks is the text view's
/// business.
final class RichBodyText {
  /// the attribute holding a line's kind.
  static let lineKey = NSAttributedString.Key("inboxRichLine")
  /// the attribute holding a character's ``RichMarks``.
  static let marksKey = NSAttributedString.Key("inboxRichMarks")
  /// the attribute holding a character's link address.
  static let hrefKey = NSAttributedString.Key("inboxRichHref")
  /// the attribute holding an inline image's Content-ID.
  static let imageKey = NSAttributedString.Key("inboxRichImage")
  /// the attribute holding an inline image's alt text.
  static let imageAltKey = NSAttributedString.Key("inboxRichImageAlt")
  /// the character an inline image takes in the text.
  static let imageCharacter = "\u{FFFC}"

  /// the text, kept in place.
  let storage: NSMutableAttributedString
  /// the kind of the last line while it is empty.
  private(set) var trailingKind = RichLineKind.paragraph
  /// whether an inline image shows as the image rather than its markdown; set before loading.
  var showsImages = false

  private struct PendingEdit {
    let location: Int
    let length: Int
    let semantics: RichSemantics
  }

  // where a shortcut just ended a style, so what is typed there next is left out of it.
  private struct Ending {
    let position: Int
    let mark: RichMarks
    let from: Int
    // the marker put back around the text when a letter or digit follows, as markdown reads it.
    let marker: String?
  }

  private var pending: PendingEdit?
  private var ending: Ending?
  // styles the Bold and Italic buttons turned on or off for what is typed at a place.
  private var toggled: (position: Int, marks: RichMarks)?

  /// hold `storage`, read as it stands.
  init(storage: NSMutableAttributedString) {
    self.storage = storage
  }

  private var text: NSString { storage.mutableString }

  /// replace the text with `markdown`: the composer's own (links written out), or with
  /// `bareLinks` markdown from elsewhere, whose bare web addresses are links too.
  func load(markdown: String, bareLinks: Bool = false) {
    load(RichText.markdownToRich(markdown, bareLinks: bareLinks))
  }

  /// replace the text with `blocks`.
  func load(_ blocks: [RichBlock]) {
    let built = NSMutableAttributedString()
    var lastKind = RichLineKind.paragraph
    var expected = 1
    var first = true
    func addLine(_ kind: RichLineKind, _ runs: [RichRun]) {
      if !first {
        built.append(NSAttributedString(string: "\n", attributes: [Self.lineKey: lastKind.encoded]))
      }
      first = false
      built.append(Self.attributed(runs, kind: kind, images: showsImages))
      lastKind = kind
    }
    for block in blocks {
      switch block {
      case .paragraph(let runs): addLine(.paragraph, runs)
      case .heading(let level, let runs): addLine(.heading(level: level), runs)
      case .bullet(let runs): addLine(.bullet, runs)
      case .ordered(let number, let runs):
        addLine(.ordered(start: number == expected ? nil : number), runs)
      case .quote(let runs): addLine(.quote, runs)
      case .code(let code):
        for line in code.components(separatedBy: "\n") {
          addLine(.code, [RichRun(text: line)])
        }
      }
      if case .ordered(let number, _) = block {
        expected = number + 1
      } else {
        expected = 1
      }
    }
    storage.setAttributedString(built)
    trailingKind = lastKind
    pending = nil
    ending = nil
    toggled = nil
  }

  // runs as text of a line of `kind`: code lines keep no styles. With `images`, an inline image
  // outside code is its one character.
  private static func attributed(_ runs: [RichRun], kind: RichLineKind, images: Bool = false)
    -> NSAttributedString
  {
    let line = NSMutableAttributedString()
    for run in runs {
      var attributes: [NSAttributedString.Key: Any] = [lineKey: kind.encoded]
      let marks = RichMarks(run.marks)
      if kind != .code {
        if !marks.isEmpty { attributes[marksKey] = marks.rawValue }
        if let href = run.href { attributes[hrefKey] = href }
      }
      guard images, kind != .code, !marks.contains(.code) else {
        line.append(NSAttributedString(string: run.text, attributes: attributes))
        continue
      }
      for piece in ComposeEdits.imagePieces(run.text) {
        switch piece {
        case .words(let words):
          line.append(NSAttributedString(string: words, attributes: attributes))
        case .image(let alt, let contentId):
          var imageAttributes = attributes
          imageAttributes[imageKey] = contentId
          imageAttributes[imageAltKey] = alt
          line.append(NSAttributedString(string: imageCharacter, attributes: imageAttributes))
        }
      }
    }
    return line
  }

  // an inline image's markdown, its alt text kept to what the markdown can hold.
  private static func imageMarkdown(alt: String, contentId: String) -> String {
    let kept = alt.filter { !["[", "]", "\\", "\n"].contains($0) }
    return "![\(kept)](cid:\(contentId))"
  }

  /// the text as rich text, a block per line: neighboring code lines are one code block.
  func blocks() -> [RichBlock] {
    var blocks: [RichBlock] = []
    var previousNumber: Int?
    var codeBefore = false
    for line in lines() {
      let kind = kind(of: line)
      var number: Int?
      switch kind {
      case .code:
        let code = text.substring(with: line.range)
        if codeBefore, case .code(let earlier) = blocks.last {
          blocks[blocks.count - 1] = .code(text: earlier + "\n" + code)
        } else {
          blocks.append(.code(text: code))
        }
      case .paragraph: blocks.append(.paragraph(runs: runs(of: line)))
      case .heading(let level): blocks.append(.heading(level: level, runs: runs(of: line)))
      case .bullet: blocks.append(.bullet(runs: runs(of: line)))
      case .quote: blocks.append(.quote(runs: runs(of: line)))
      case .ordered(let start):
        let shown = start ?? ((previousNumber ?? 0) + 1)
        number = shown
        blocks.append(.ordered(number: shown, runs: runs(of: line)))
      }
      previousNumber = number
      codeBefore = kind == .code
    }
    return blocks
  }

  /// the text as this app's markdown, the message's plain-text part.
  var markdown: String { RichText.richToMarkdown(blocks()) }

  /// the runs of the text of `line`: with `images`, an inline image as its markdown, as the message
  /// holds it; without, as its one character, so offsets match the text's.
  func runs(of line: RichLine, images: Bool = true) -> [RichRun] {
    var runs: [RichRun] = []
    guard line.length > 0 else { return runs }
    storage.enumerateAttributes(in: line.range) { attributes, range, _ in
      let marks = RichMarks(rawValue: attributes[Self.marksKey] as? Int ?? 0)
      var shown = text.substring(with: range)
      if images {
        if let contentId = attributes[Self.imageKey] as? String {
          let alt = attributes[Self.imageAltKey] as? String ?? ""
          shown = String(
            repeating: Self.imageMarkdown(alt: alt, contentId: contentId), count: range.length)
        } else if showsImages {
          // an image character pasted from elsewhere is no image of this message.
          shown = shown.replacingOccurrences(of: Self.imageCharacter, with: "")
        }
      }
      runs.append(
        RichRun(text: shown, marks: marks.marks, href: attributes[Self.hrefKey] as? String))
    }
    return RichText.normalizeRuns(runs)
  }

  // the inline images of `line`, in order, as their Content-ID and alt text.
  private func images(of line: RichLine) -> [(contentId: String, alt: String)] {
    var found: [(contentId: String, alt: String)] = []
    guard line.length > 0 else { return found }
    storage.enumerateAttribute(Self.imageKey, in: line.range) { value, range, _ in
      guard let contentId = value as? String else { return }
      let alt = storage.attribute(Self.imageAltKey, at: range.location, effectiveRange: nil)
      for _ in 0..<range.length { found.append((contentId, alt as? String ?? "")) }
    }
    return found
  }

  /// puts inline images, given as alt text and Content-ID, in at `location`, a line apiece.
  ///
  /// as Android's `RichBody.insertImages`: the line is split there, and nothing after it leaves
  /// a plain line. Returns the caret after: the start of what followed `location`.
  func insertImages(_ images: [(alt: String, contentId: String)], at location: Int) -> Int {
    guard !images.isEmpty else { return location }
    let line = line(at: location)
    let split = min(max(location, line.start), line.end)
    let inserted = NSMutableAttributedString()
    if split > line.start {
      inserted.append(
        NSAttributedString(string: "\n", attributes: [Self.lineKey: kind(of: line).encoded]))
    }
    let plain: [NSAttributedString.Key: Any] = [Self.lineKey: RichLineKind.paragraph.encoded]
    for image in images {
      var attributes = plain
      attributes[Self.imageKey] = image.contentId
      attributes[Self.imageAltKey] = image.alt
      inserted.append(NSAttributedString(string: Self.imageCharacter, attributes: attributes))
      inserted.append(NSAttributedString(string: "\n", attributes: plain))
    }
    storage.insert(inserted, at: split)
    let caret = split + inserted.length
    if split == line.end { setKind(.paragraph, of: self.line(at: caret)) }
    pending = nil
    ending = nil
    toggled = nil
    return caret
  }

  /// the lines, in order; an empty text has one empty line.
  func lines() -> [RichLine] {
    let string = text
    let length = string.length
    var found: [RichLine] = []
    var start = 0
    while true {
      let lineBreak = string.range(
        of: "\n", options: .literal, range: NSRange(location: start, length: length - start))
      if lineBreak.location == NSNotFound {
        found.append(RichLine(start: start, end: length, hasBreak: false))
        return found
      }
      found.append(RichLine(start: start, end: lineBreak.location, hasBreak: true))
      start = lineBreak.location + 1
    }
  }

  /// the index of the line `location` is on (a line's end, before its break, is on it).
  func lineIndex(at location: Int, in lines: [RichLine]) -> Int {
    lines.firstIndex { line in location <= line.end } ?? lines.count - 1
  }

  /// the line `location` is on.
  func line(at location: Int) -> RichLine {
    let all = lines()
    return all[lineIndex(at: location, in: all)]
  }

  /// the kind of `line`.
  func kind(of line: RichLine) -> RichLineKind {
    if line.start < storage.length {
      RichLineKind(
        encoded: storage.attribute(Self.lineKey, at: line.start, effectiveRange: nil)
          as? String)
    } else {
      trailingKind
    }
  }

  /// make `line` of `kind`; a code line keeps no styles or links.
  func setKind(_ kind: RichLineKind, of line: RichLine) {
    let full = line.fullRange
    if full.length > 0 {
      storage.addAttribute(Self.lineKey, value: kind.encoded, range: full)
      if kind == .code {
        storage.removeAttribute(Self.marksKey, range: full)
        storage.removeAttribute(Self.hrefKey, range: full)
      }
    }
    if !line.hasBreak { trailingKind = kind }
  }

  private func marks(at location: Int) -> RichMarks {
    RichMarks(
      rawValue: storage.attribute(Self.marksKey, at: location, effectiveRange: nil) as? Int
        ?? 0)
  }

  private func href(at location: Int) -> String? {
    storage.attribute(Self.hrefKey, at: location, effectiveRange: nil) as? String
  }

  /// what text typed at `location` takes on: its line's kind, the styles of the letter before it
  /// (inline code and links only inside them, not at their ends), or of the one after it at a
  /// line's start.
  func semantics(at location: Int) -> RichSemantics {
    let line = line(at: location)
    let kind = kind(of: line)
    var marks = RichMarks()
    var href: String?
    if kind != .code {
      if location > line.start {
        marks = self.marks(at: location - 1)
        href = self.href(at: location - 1)
        let after = location < line.end ? self.marks(at: location) : RichMarks()
        if !after.contains(.code) { marks.remove(.code) }
        if href != nil && (location >= line.end || self.href(at: location) != href) { href = nil }
      } else if location < line.end {
        marks = self.marks(at: location)
        marks.remove(.code)
      }
      if let ending, ending.position == location { marks.remove(ending.mark) }
      if let toggled, toggled.position == location { marks.formSymmetricDifference(toggled.marks) }
    }
    return RichSemantics(kind: kind, marks: marks, href: href)
  }

  /// note the change about to replace `range` with `replacement`.
  func willChange(_ range: NSRange, replacement: String) {
    pending = PendingEdit(
      location: range.location, length: (replacement as NSString).length,
      semantics: semantics(at: range.location))
  }

  /// settles the change noted by ``willChange(_:replacement:)`` once it is in the text.
  ///
  /// `selection` is the selection after it: what was typed gets its line's kind and styles, and
  /// the markdown shortcut it completes applies. Returns the selection after that.
  func didChange(selection: NSRange) -> NSRange {
    guard let edit = pending else { return selection }
    pending = nil
    let ended = ending
    ending = nil
    toggled = nil
    let inserted = NSRange(location: edit.location, length: edit.length)
    guard NSMaxRange(inserted) <= storage.length else { return selection }
    give(edit.semantics, to: inserted)
    if (text.substring(with: inserted) as NSString).contains("\n"),
      NSMaxRange(inserted) == storage.length
    {
      trailingKind = edit.semantics.kind
    }
    settleKinds(from: inserted.location, to: NSMaxRange(inserted))
    let caret = selection.location
    guard edit.length > 0, selection.length == 0, caret == NSMaxRange(inserted) else {
      return selection
    }
    if let ended, ended.position == edit.location, let marker = ended.marker,
      Self.isWordCharacter(text.substring(with: NSRange(location: edit.location, length: 1)))
    {
      return NSRange(location: putBack(ended, marker: marker, typedEnd: caret), length: 0)
    }
    let typed = text.substring(with: inserted)
    if typed == "\n" {
      return NSRange(location: enter(at: edit.location), length: 0)
    } else {
      return NSRange(location: typedKey(caret: caret), length: 0)
    }
  }

  private func give(_ semantics: RichSemantics, to range: NSRange) {
    guard range.length > 0 else { return }
    storage.addAttribute(Self.lineKey, value: semantics.kind.encoded, range: range)
    if semantics.marks.isEmpty {
      storage.removeAttribute(Self.marksKey, range: range)
    } else {
      storage.addAttribute(Self.marksKey, value: semantics.marks.rawValue, range: range)
    }
    if let href = semantics.href {
      storage.addAttribute(Self.hrefKey, value: href, range: range)
    } else {
      storage.removeAttribute(Self.hrefKey, range: range)
    }
    var search = range
    while true {
      let lineBreak = text.range(of: "\n", options: .literal, range: search)
      if lineBreak.location == NSNotFound { break }
      storage.removeAttribute(Self.marksKey, range: lineBreak)
      storage.removeAttribute(Self.hrefKey, range: lineBreak)
      search = NSRange(
        location: NSMaxRange(lineBreak), length: NSMaxRange(range) - NSMaxRange(lineBreak))
    }
  }

  // give each line from `start` to `end` one kind, its first character's, and keep the last
  // line's kind for when it is empty.
  private func settleKinds(from start: Int, to end: Int) {
    let all = lines()
    let first = lineIndex(at: start, in: all)
    let last = lineIndex(at: end, in: all)
    for index in first...last {
      setKind(kind(of: all[index]), of: all[index])
    }
    if let final = all.last, final.length > 0 { trailingKind = kind(of: final) }
  }

  // a letter or digit typed right after `*bold*` or `_italic_` puts the markers back around the
  // text, unstyled. The caret after.
  private func putBack(_ ended: Ending, marker: String, typedEnd: Int) -> Int {
    let range = NSRange(location: ended.from, length: typedEnd - ended.from)
    storage.enumerateAttribute(Self.marksKey, in: range) { value, part, _ in
      var marks = RichMarks(rawValue: value as? Int ?? 0)
      marks.remove(ended.mark)
      setMarks(marks, part)
    }
    insertPlain(marker, at: ended.position)
    insertPlain(marker, at: ended.from)
    return typedEnd + 2 * (marker as NSString).length
  }

  private func setMarks(_ marks: RichMarks, _ range: NSRange) {
    if marks.isEmpty {
      storage.removeAttribute(Self.marksKey, range: range)
    } else {
      storage.addAttribute(Self.marksKey, value: marks.rawValue, range: range)
    }
  }

  private func insertPlain(_ string: String, at location: Int) {
    let kind = kind(of: line(at: location))
    storage.insert(
      NSAttributedString(string: string, attributes: [Self.lineKey: kind.encoded]), at: location)
  }

  // enter just typed at `location`: a list, quote or code block carries on to the new line; an
  // empty list item or quote line, or a third empty code line, ends it; a heading's new line is
  // text. The caret after.
  private func enter(at location: Int) -> Int {
    var all = lines()
    let current = lineIndex(at: location + 1, in: all)
    let previous = all[current - 1]
    let previousKind = kind(of: previous)
    if previousKind != .code {
      linkFinished(previous, before: text.substring(with: previous.range))
      all = lines()
    }
    let line = all[current]
    let lineKind = kind(of: line)
    if previousKind.endsOnEmptyEnter && previous.length == 0 && line.length == 0 {
      storage.deleteCharacters(in: NSRange(location: location, length: 1))
      setKind(.paragraph, of: self.line(at: location))
      return location
    }
    if current >= 3, line.length == 0, previousKind == .code, previous.length == 0,
      kind(of: all[current - 2]) == .code, all[current - 2].length == 0,
      kind(of: all[current - 3]) == .code
    {
      let from = all[current - 2].start
      storage.deleteCharacters(in: NSRange(location: from, length: 2))
      setKind(.paragraph, of: self.line(at: from))
      return from
    }
    if case .heading = previousKind, line.length == 0 {
      setKind(.paragraph, of: line)
    } else if case .ordered = previousKind, case .ordered(let start) = lineKind, start != nil {
      setKind(.ordered(start: nil), of: line)
    }
    return location + 1
  }

  // a key typed before `caret`: a space after a web address links it; line starts make a
  // heading, quote, code block or list; closing markers style what they wrap. The caret after.
  private func typedKey(caret: Int) -> Int {
    let line = line(at: caret)
    let kind = kind(of: line)
    guard kind != .code else { return caret }
    let before = text.substring(with: NSRange(location: line.start, length: caret - line.start))
    if before.hasSuffix(" "), linkFinished(line, before: String(before.dropLast())) {
      return caret
    }
    if kind == .paragraph, let started = blockStart(line, before: before, caret: caret) {
      return started
    }
    let beforeLength = (before as NSString).length
    if beforeLength >= 2 && marks(at: caret - 2).contains(.code) { return caret }
    if let match = Self.match(Self.codeInput, before) {
      let range = match.range(at: 1)
      let caretAfter = wrap(line, range, open: 1, close: 1) { inner in
        storage.removeAttribute(Self.hrefKey, range: inner)
        setMarks(.code, inner)
      }
      ending = Ending(
        position: caretAfter, mark: .code, from: line.start + range.location, marker: nil)
      return caretAfter
    }
    let styles: [(NSRegularExpression, RichMarks, String)] = [
      (Self.strikeInput, .strike, "~~"), (Self.starInput, .bold, "*"),
      (Self.underscoreInput, .italic, "_"),
    ]
    for (pattern, mark, marker) in styles {
      guard let match = Self.match(pattern, before) else { continue }
      let range = match.range(at: 1)
      let length = (marker as NSString).length
      let caretAfter = wrap(line, range, open: length, close: length) { inner in
        storage.enumerateAttribute(Self.marksKey, in: inner) { value, part, _ in
          setMarks(RichMarks(rawValue: value as? Int ?? 0).union(mark), part)
        }
      }
      ending = Ending(
        position: caretAfter, mark: mark, from: line.start + range.location,
        marker: mark == .strike ? nil : marker)
      return caretAfter
    }
    if let match = Self.match(Self.linkInput, before) {
      let whole = match.range
      let words = (before as NSString).substring(with: match.range(at: 1))
      let typedHref = (before as NSString).substring(with: match.range(at: 2))
      let bang = whole.location > 0 && (before as NSString).character(at: whole.location - 1) == 33
      guard !bang, !Self.insideCodeSpan(before, whole.location),
        !words.trimmingCharacters(in: .whitespaces).isEmpty,
        let href = WebLinks.safeHref(typedHref)
      else { return caret }
      return wrap(line, whole, open: 1, close: (typedHref as NSString).length + 3) { inner in
        storage.addAttribute(Self.hrefKey, value: href, range: inner)
      }
    }
    return caret
  }

  // style the text between markers of `open` and `close` characters around `range` of `line`,
  // and take the markers out. The caret after.
  private func wrap(
    _ line: RichLine, _ range: NSRange, open: Int, close: Int, style: (NSRange) -> Void
  ) -> Int {
    let from = line.start + range.location
    let to = from + range.length
    style(NSRange(location: from + open, length: range.length - open - close))
    storage.deleteCharacters(in: NSRange(location: to - close, length: close))
    storage.deleteCharacters(in: NSRange(location: from, length: open))
    return to - open - close
  }

  // `# `, `> `, "``` ", `- `, `* `, `+ ` or `1. ` typed at a paragraph's start. The caret after,
  // or nil when it is none of them.
  private func blockStart(_ line: RichLine, before: String, caret: Int) -> Int? {
    var kind: RichLineKind?
    if let heading = Self.match(Self.headingStart, before) {
      kind = .heading(level: heading.range(at: 1).length)
    } else if Self.match(Self.quoteStart, before) != nil {
      kind = .quote
    } else if Self.match(Self.codeStart, before) != nil {
      kind = .code
    } else if Self.match(Self.bulletStart, before) != nil {
      kind = .bullet
    } else if let ordered = Self.match(Self.orderedStart, before),
      let number = Int((before as NSString).substring(with: ordered.range(at: 1)))
    {
      kind = .ordered(start: number)
    }
    guard let kind else { return nil }
    storage.deleteCharacters(in: NSRange(location: line.start, length: caret - line.start))
    setKind(kind, of: self.line(at: line.start))
    return line.start
  }

  // link the web address that ends `before`, the start of `line`, once a space or line break
  // follows it, unless it is in code or already a link. A photo bounds an address as a space does
  // (Android's links found without its images). Whether it linked one.
  @discardableResult
  private func linkFinished(_ line: RichLine, before: String) -> Bool {
    // the same length, so the link's offsets still count the photo.
    let text = before.replacingOccurrences(of: Self.imageCharacter, with: " ")
    guard let found = WebLinks.finishedWebLink(text) else { return false }
    let range = NSRange(location: line.start + found.start, length: found.end - found.start)
    var taken = false
    storage.enumerateAttributes(in: range) { attributes, _, stop in
      let marks = RichMarks(rawValue: attributes[Self.marksKey] as? Int ?? 0)
      if attributes[Self.hrefKey] != nil || marks.contains(.code) {
        taken = true
        stop.pointee = true
      }
    }
    guard !taken else { return false }
    storage.addAttribute(Self.hrefKey, value: found.href, range: range)
    return true
  }

  /// turns the line back into a paragraph if Delete at `selection` should; whether it did.
  ///
  /// that is the caret at the start of a list item, heading, quote line or a code block's first
  /// line.
  func liftLine(selection: NSRange) -> Bool {
    guard selection.length == 0 else { return false }
    let all = lines()
    let index = lineIndex(at: selection.location, in: all)
    let line = all[index]
    let kind = kind(of: line)
    guard line.start == selection.location, kind != .paragraph else { return false }
    if kind == .code && index > 0 && self.kind(of: all[index - 1]) == .code { return false }
    setKind(.paragraph, of: line)
    pending = nil
    return true
  }

  /// turn `mark` on or off for the selection (off when all of it has it), or for what is typed
  /// next at the caret.
  func toggle(_ mark: RichMarks, selection: NSRange) {
    if selection.length == 0 {
      var marks = toggled?.position == selection.location ? toggled?.marks ?? [] : []
      marks.formSymmetricDifference(mark)
      toggled = (selection.location, marks)
      return
    }
    var parts: [NSRange] = []
    for line in lines() where kind(of: line) != .code {
      let part = NSIntersectionRange(line.range, selection)
      if part.length > 0 { parts.append(part) }
    }
    let all = parts.allSatisfy { part in
      var has = true
      storage.enumerateAttribute(Self.marksKey, in: part) { value, _, stop in
        if !RichMarks(rawValue: value as? Int ?? 0).contains(mark) {
          has = false
          stop.pointee = true
        }
      }
      return has
    }
    for part in parts {
      storage.enumerateAttribute(Self.marksKey, in: part) { value, range, _ in
        var marks = RichMarks(rawValue: value as? Int ?? 0)
        if all {
          marks.remove(mark)
        } else if !marks.contains(.code) {
          marks.insert(mark)
        }
        setMarks(marks, range)
      }
    }
  }

  /// what the link button opens the dialog for with `selection`: the link it starts in, the
  /// selected text on its first line, or a new link at the caret; nil on a code line.
  func linkEdit(selection: NSRange) -> RichLinkEdit? {
    let line = line(at: selection.location)
    guard kind(of: line) != .code else { return nil }
    let start = selection.location - line.start
    let end = min(start + selection.length, line.length)
    return RichLinkEdit(
      lineStart: line.start,
      request: RichLinks.linkRequest(runs(of: line, images: false), start: start, end: end))
  }

  /// the link around `location` (from just before its first letter to just after its last), for
  /// the dialog to edit; nil if none.
  func linkAround(_ location: Int) -> RichLinkEdit? {
    let line = line(at: location)
    guard kind(of: line) != .code,
      let link = RichLinks.runLinkAround(
        runs(of: line, images: false), offset: location - line.start)
    else { return nil }
    return RichLinkEdit(
      lineStart: line.start,
      request: LinkRequest(
        mode: .edit, start: link.start, end: link.end, text: link.text, href: link.href))
  }

  /// saves the link dialog for `edit` with `words` and the address `href`; the caret after.
  func saveLink(_ edit: RichLinkEdit, words: String, href: String) -> Int {
    let line = line(at: edit.lineStart)
    let runs = RichLinks.saveLink(
      runs(of: line, images: false), request: edit.request, text: words, typedHref: href)
    replaceRuns(of: line, with: runs)
    return edit.lineStart + edit.request.start + (words as NSString).length
  }

  /// turn the link `edit` is for back into plain text, its words kept.
  func removeLink(_ edit: RichLinkEdit) {
    let line = line(at: edit.lineStart)
    let runs = runs(of: line, images: false)
    guard let link = RichLinks.runLinkAround(runs, offset: edit.request.start) else { return }
    replaceRuns(of: line, with: RichLinks.removeLink(runs, link: link))
  }

  // replace `line`'s text with `runs`, whose image characters take the line's images in order.
  private func replaceRuns(of line: RichLine, with runs: [RichRun]) {
    let kind = kind(of: line)
    let images = images(of: line)
    let replacement = NSMutableAttributedString(
      attributedString: Self.attributed(runs, kind: kind))
    if !images.isEmpty {
      let string = replacement.string as NSString
      var search = NSRange(location: 0, length: string.length)
      for image in images {
        let found = string.range(of: Self.imageCharacter, options: .literal, range: search)
        if found.location == NSNotFound { break }
        replacement.addAttributes(
          [Self.imageKey: image.contentId, Self.imageAltKey: image.alt], range: found)
        search = NSRange(location: NSMaxRange(found), length: string.length - NSMaxRange(found))
      }
    }
    storage.replaceCharacters(in: line.range, with: replacement)
    pending = nil
  }

  private static let space =
    "\\t\\n\\u000B\\f\\r \\u00A0\\u1680\\u2000-\\u200A\\u2028\\u2029\\u202F\\u205F\\u3000\\uFEFF"
  private static let word = "\\p{L}\\p{Nd}\\p{M}"

  private static func pattern(_ source: String) -> NSRegularExpression {
    try! NSRegularExpression(pattern: source)
  }

  // tiptap's markdown shortcuts, as the web composer has them, with latr's `*bold*` and
  // `_italic_`: no letter, digit, backtick or second marker just outside the markers, and no space
  // just inside.
  private static let headingStart = pattern("^(#{1,6}) $")
  private static let quoteStart = pattern("^> $")
  private static let codeStart = pattern("^(?:```|~~~)([a-z]+)? $")
  private static let bulletStart = pattern("^[-*+] $")
  private static let orderedStart = pattern("^(\\d{1,9})\\. $")
  private static let codeInput = pattern("(?:^|[^`])(`([^`]+)`)$")
  private static let strikeInput = pattern("(?:^|\\s)(~~(?!\\s+~~)([^~]+)~~(?!\\s+~~))$")
  private static let starInput = pattern(
    "(?<![\(word)*`])(\\*([^*\(space)](?:[^*]*[^*\(space)])?)\\*)$")
  private static let underscoreInput = pattern(
    "(?<![\(word)_`])(_([^_\(space)](?:[^_]*[^_\(space)])?)_)$")
  private static let linkInput = pattern(
    "\\[([^\\[\\]]+)\\]\\(((?:[^\\s()]|\\([^\\s()]*\\))+)\\)$")
  private static let wordCharacter = pattern("^[\(word)]$")

  private static func match(_ pattern: NSRegularExpression, _ text: String) -> NSTextCheckingResult?
  {
    pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
  }

  private static func isWordCharacter(_ character: String) -> Bool {
    match(wordCharacter, character) != nil
  }

  // whether an opening backtick before `index` is still unclosed, as CommonMark pairs them.
  private static func insideCodeSpan(_ text: String, _ index: Int) -> Bool {
    let units = Array(text.utf16)
    let backtick = UInt16(UInt8(ascii: "`"))
    var open = 0
    var position = 0
    while position < index {
      if units[position] != backtick {
        position += 1
      } else {
        var run = 0
        while position < index && units[position] == backtick {
          run += 1
          position += 1
        }
        open = open == 0 ? run : (run == open ? 0 : open)
      }
    }
    return open > 0
  }
}
