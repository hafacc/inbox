import Foundation

/// a search operator the field turns into chips, in the order completion lists them.
public enum SearchOperator: String, Sendable, Hashable, Codable, CaseIterable {
  /// `from:`
  case from
  /// `to:`
  case to
  /// `cc:`
  case cc
  /// `bcc:`
  case bcc
  /// `subject:`
  case subject
  /// `in:`
  case inMailbox = "in"
  /// `is:`
  case isState = "is"
  /// `has:`
  case has
  /// `label:`
  case label
  /// `filename:`
  case filename
  /// `after:`
  case after
  /// `before:`
  case before
  /// `older_than:`
  case olderThan = "older_than"
  /// `newer_than:`
  case newerThan = "newer_than"
  /// `larger:`
  case larger
  /// `smaller:`
  case smaller
  /// `size:`
  case size
  /// `list:`
  case list
  /// `deliveredto:`
  case deliveredTo = "deliveredto"
  /// `category:`
  case category
}

/// a finished operator shown as a chip, or a finished `#tag` (``Search/tagChip``) in the field.
public struct SearchChip: Sendable, Hashable, Codable {
  /// operator, lower-case; ``Search/tagChip`` for a `#tag`.
  public let `operator`: String
  /// value without quotes; a tag's name without `#`.
  public let value: String
  /// written with a leading `-`.
  public let negated: Bool

  /// make a chip.
  public init(operator: String, value: String, negated: Bool) {
    self.operator = `operator`
    self.value = value
    self.negated = negated
  }
}

/// what the token under the cursor is: an operator name being typed, or the value of one.
public enum SearchCompletionContext: Sendable, Hashable, Codable {
  /// an operator name being typed: the name so far (without `-`) and the free text it replaces.
  case operatorName(prefix: String, negated: Bool, start: Int, end: Int)
  /// an operator's value being typed: the value so far and whole (without an opening quote), and
  /// the whole token's free text.
  case value(
    operator: SearchOperator, prefix: String, value: String, negated: Bool, start: Int, end: Int)

  /// what is typed so far, without `-` or an opening quote.
  public var prefix: String {
    switch self {
    case .operatorName(let prefix, _, _, _), .value(_, let prefix, _, _, _, _): prefix
    }
  }

  /// written with a leading `-`.
  public var negated: Bool {
    switch self {
    case .operatorName(_, let negated, _, _), .value(_, _, _, let negated, _, _): negated
    }
  }

  /// start of the free text a completion replaces.
  public var start: Int {
    switch self {
    case .operatorName(_, _, let start, _), .value(_, _, _, _, let start, _): start
    }
  }

  /// end of the free text a completion replaces.
  public var end: Int {
    switch self {
    case .operatorName(_, _, _, let end), .value(_, _, _, _, _, let end): end
    }
  }

  private enum CodingKeys: String, CodingKey {
    case kind, `operator`, prefix, value, negated, start, end
  }

  /// decode a context from its `kind`-tagged JSON; a value context without `value` takes `prefix`.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let prefix = try container.decode(String.self, forKey: .prefix)
    let negated = try container.decode(Bool.self, forKey: .negated)
    let start = try container.decode(Int.self, forKey: .start)
    let end = try container.decode(Int.self, forKey: .end)
    if try container.decode(String.self, forKey: .kind) == "value" {
      self = .value(
        operator: try container.decode(SearchOperator.self, forKey: .operator), prefix: prefix,
        value: try container.decodeIfPresent(String.self, forKey: .value) ?? prefix,
        negated: negated, start: start,
        end: end)
    } else {
      self = .operatorName(prefix: prefix, negated: negated, start: start, end: end)
    }
  }

  /// encode a context as `kind`-tagged JSON.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .operatorName:
      try container.encode("operator", forKey: .kind)
    case .value(let searchOperator, _, let value, _, _, _):
      try container.encode("value", forKey: .kind)
      try container.encode(searchOperator, forKey: .operator)
      try container.encode(value, forKey: .value)
    }
    try container.encode(prefix, forKey: .prefix)
    try container.encode(negated, forKey: .negated)
    try container.encode(start, forKey: .start)
    try container.encode(end, forKey: .end)
  }
}

/// search field text split into chips and the text left in the input.
public struct ParsedQuery: Sendable, Hashable, Codable {
  /// finished operators, in order.
  public let chips: [SearchChip]
  /// the text with the chips taken out.
  public let free: String
  /// the cursor's place in `free`, a UTF-16 offset.
  public let cursor: Int
  /// what the token under the cursor completes to; nil without a cursor or inside a quote or group.
  public let context: SearchCompletionContext?
}

/// a completion offered for a context.
public struct SearchCandidate: Sendable, Hashable, Codable {
  /// what the list shows.
  public let label: String
  /// what goes into the query: `from:` for an operator, the bare value for a value.
  public let value: String
  /// second line, or nil.
  public let detail: String?

  /// make a candidate.
  public init(label: String, value: String, detail: String?) {
    self.label = label
    self.value = value
    self.detail = detail
  }
}

/// what completion needs besides the context.
public struct SearchCompletionOptions: Sendable, Hashable {
  /// epoch ms, for date shortcuts.
  public let now: Int64
  /// the zone the date shortcuts are counted in.
  public let timeZone: TimeZone
  /// label names, for `label:`.
  public let labels: [String]
  /// contacts and recent senders, best first, for `from:`, `to:`, `cc:`, `bcc:`, `deliveredto:`.
  public let contacts: [Mailbox]

  /// make options.
  public init(
    now: Int64, timeZone: TimeZone = .current, labels: [String] = [], contacts: [Mailbox] = []
  ) {
    self.now = now
    self.timeZone = timeZone
    self.labels = labels
    self.contacts = contacts
  }
}

/// a run of query text between whitespace; quotes and `()`/`{}` groups may hold whitespace.
public struct QueryToken: Sendable, Hashable {
  /// UTF-16 offset of its first character.
  public let start: Int
  /// UTF-16 offset just past its last character.
  public let end: Int
  /// its text.
  public let text: String
  /// false when a quote or group is still open at the end of the text.
  public let complete: Bool
}

/// free text and cursor after a change.
public struct SearchEdit: Sendable, Hashable, Codable {
  /// the free text.
  public let text: String
  /// the cursor, a UTF-16 offset.
  public let cursor: Int

  /// make an edit.
  public init(text: String, cursor: Int) {
    self.text = text
    self.cursor = cursor
  }
}

/// chips, free text and cursor after a chip turns back into text.
public struct UnchippedQuery: Sendable, Hashable, Codable {
  /// the chips left.
  public let chips: [SearchChip]
  /// the free text.
  public let free: String
  /// the cursor, a UTF-16 offset.
  public let cursor: Int
}

/// the search field (`shared/src/search.ts`): Gmail query text split into chips (finished
/// operators) and free text, with Tab completion.
public enum Search {
  /// operators the field turns into chips, in the order completion lists them.
  public static let operators: [SearchOperator] = SearchOperator.allCases

  /// the few operators offered before anything is typed; typing completes every operator.
  public static let commonOperators: [SearchOperator] = [.from, .to, .subject, .has, .isState]

  /// what each operator matches, shown beside it in completion.
  public static func operatorDetail(_ searchOperator: SearchOperator) -> String {
    switch searchOperator {
    case .from: "Sender"
    case .to: "Recipient"
    case .cc: "Copied"
    case .bcc: "Blind-copied"
    case .subject: "Words in the subject"
    case .inMailbox: "Mailbox"
    case .isState: "State: unread, starred, snoozed, done\u{2026}"
    case .has: "Attachment, Drive file\u{2026}"
    case .label: "Label"
    case .filename: "Attachment name or type"
    case .after: "Sent after a date"
    case .before: "Sent before a date"
    case .olderThan: "Older than (1d, 2m, 1y)"
    case .newerThan: "Newer than (1d, 2m, 1y)"
    case .larger: "Larger than a size"
    case .smaller: "Smaller than a size"
    case .size: "Larger than a size in bytes"
    case .list: "Mailing list"
    case .deliveredTo: "Delivered to an address"
    case .category: "Inbox category"
    }
  }

  /// one example query per operator, for the search help.
  public static func operatorExample(_ searchOperator: SearchOperator) -> String {
    switch searchOperator {
    case .from: "from:maya@example.com"
    case .to: "to:me"
    case .cc: "cc:team@example.com"
    case .bcc: "bcc:alex"
    case .subject: "subject:invoice"
    case .inMailbox: "in:snoozed"
    case .isState: "is:unread"
    case .has: "has:attachment"
    case .label: "label:receipts"
    case .filename: "filename:pdf"
    case .after: "after:2026/01/31"
    case .before: "before:2026/06/01"
    case .olderThan: "older_than:1y"
    case .newerThan: "newer_than:2d"
    case .larger: "larger:10M"
    case .smaller: "smaller:1M"
    case .size: "size:500000"
    case .list: "list:news@example.com"
    case .deliveredTo: "deliveredto:user@hafa.cc"
    case .category: "category:promotions"
    }
  }

  /// the `operator` of a chip made from a `#tag`, which searches as the text it is.
  public static let tagChip = "#"

  /// most label or contact candidates returned.
  public static let maxHookCandidates = 8

  /// chips that are ours, not Gmail's: answered from Firestore and the outbox, not sent to Gmail.
  public static let localChips: [(operator: String, value: String)] = [
    ("is", "snoozed"), ("is", "todo"), ("in", "outbox"),
  ]

  /// values completed for `in:`.
  public static let inValues = ["inbox", "sent", "drafts", "outbox", "spam", "trash", "anywhere"]

  /// values completed for `is:`.
  public static let isValues = [
    "unread", "read", "starred", "pinned", "snoozed", "done", "todo", "important", "muted",
  ]

  /// our own search terms (Gmail has none of them) and what each lists, for the search help.
  public static let ownTerms: [(term: String, detail: String)] = [
    ("is:snoozed", "Snoozed mail and todos"),
    ("is:pinned", "Pinned mail and todos, as is:starred"),
    ("is:done", "Mail out of the inbox and done todos"),
    ("is:todo", "Only todos"),
    ("in:outbox", "Mail waiting to be sent"),
    ("#receipts", "A label's mail and todos, or todos with that tag"),
  ]

  /// values completed for `has:`.
  public static let hasValues = [
    "attachment", "drive", "document", "spreadsheet", "presentation", "youtube", "userlabels",
    "nouserlabels",
  ]

  /// values completed for `category:`.
  public static let categoryValues = [
    "primary", "social", "promotions", "updates", "forums", "reservations", "purchases",
  ]

  /// values completed for `larger:`, `smaller:` and `size:`.
  public static let sizeValues = ["1M", "5M", "10M", "25M"]

  /// values completed for `older_than:` and `newer_than:`, with their labels.
  public static let ageValues: [(value: String, label: String)] = [
    ("1d", "1 day"), ("7d", "7 days"), ("1m", "1 month"), ("1y", "1 year"),
  ]

  /// date shortcuts offered for `after:` and `before:`: label and days back.
  public static let dateShortcuts: [(label: String, days: Int)] = [
    ("today", 0), ("yesterday", 1), ("last week", 7),
  ]

  private static let contactOperators: Set<SearchOperator> = [
    .from, .to, .cc, .bcc, .deliveredTo,
  ]

  private static let openParen: UInt16 = 0x28
  private static let closeParen: UInt16 = 0x29
  private static let openBrace: UInt16 = 0x7B
  private static let closeBrace: UInt16 = 0x7D

  private static func isQuoteOrBracket(_ unit: UInt16) -> Bool {
    unit == SearchText.quote || unit == openParen || unit == closeParen || unit == openBrace
      || unit == closeBrace
  }

  /// split query text into tokens at whitespace outside quotes and groups.
  public static func tokenize(_ text: String) -> [QueryToken] {
    let units = SearchText.units(text)
    var tokens: [QueryToken] = []
    var index = 0
    while index < units.count {
      if SearchText.isSpace(units[index]) {
        index += 1
        continue
      }
      let start = index
      var open: [UInt16] = []
      var complete = true
      while index < units.count {
        let unit = units[index]
        if open.isEmpty && SearchText.isSpace(unit) { break }
        if unit == SearchText.quote {
          let close = SearchText.indexOf(units, SearchText.quote, from: index + 1)
          if close < 0 {
            index = units.count
            complete = false
            break
          }
          index = close + 1
          continue
        }
        if unit == openParen {
          open.append(closeParen)
        } else if unit == openBrace {
          open.append(closeBrace)
        } else if unit == open.last {
          open.removeLast()
        }
        index += 1
      }
      if !open.isEmpty { complete = false }
      tokens.append(
        QueryToken(
          start: start, end: index, text: SearchText.slice(units, start, index),
          complete: complete))
    }
    return tokens
  }

  /// the chip a token makes when finished, or nil for free text.
  ///
  /// With `tags`, a token that is one whole `#tag` (as todos have them, optionally after `-`)
  /// makes a ``tagChip`` chip.
  public static func tokenChip(_ token: QueryToken, tags: Bool = false) -> SearchChip? {
    if !token.complete { return nil }
    let units = SearchText.units(token.text)
    if tags {
      let minus = units.first == SearchText.minus ? 1 : 0
      let body = SearchText.slice(units, minus)
      let spans = Tags.parseTags(body)
      if spans.count == 1, spans[0].start == 0, spans[0].end == SearchText.length(body) {
        return SearchChip(
          operator: tagChip, value: SearchText.slice(body, 1), negated: minus == 1)
      }
    }
    let negated = units.first == SearchText.minus
    guard let term = SearchText.operatorTerm(negated ? Array(units.dropFirst()) : units) else {
      return nil
    }
    let raw = term.value
    let searchOperator = term.name.lowercased()
    if SearchOperator(rawValue: searchOperator) == nil { return nil }
    let rawUnits = SearchText.units(raw)
    let value: String
    if rawUnits.count >= 2, rawUnits.first == SearchText.quote, rawUnits.last == SearchText.quote,
      !rawUnits.dropFirst().dropLast().contains(SearchText.quote)
    {
      value = JavaScriptText.trim(SearchText.slice(rawUnits, 1, rawUnits.count - 1))
    } else if !rawUnits.contains(where: isQuoteOrBracket) {
      value = raw
    } else {
      return nil
    }
    if value.isEmpty {
      return nil
    } else {
      return SearchChip(operator: searchOperator, value: value, negated: negated)
    }
  }

  /// a chip as query text.
  ///
  /// `-from:"Maya Chen"`; quoted when the value has spaces, quotes or brackets. A tag chip is its
  /// `#tag`.
  public static func formatChip(_ chip: SearchChip) -> String {
    let minus = chip.negated ? "-" : ""
    if chip.operator == tagChip {
      return "\(minus)#\(chip.value)"
    } else {
      let needsQuotes = chip.value.utf16.contains { unit in
        SearchText.isSpace(unit) || isQuoteOrBracket(unit)
      }
      let value =
        needsQuotes ? "\"\(chip.value.replacingOccurrences(of: "\"", with: ""))\"" : chip.value
      return "\(minus)\(chip.operator):\(value)"
    }
  }

  /// whether a chip is one of ours (`is:snoozed`, `is:todo`, `in:outbox`), to be answered locally.
  public static func isLocalChip(_ chip: SearchChip) -> Bool {
    let value = chip.value.lowercased()
    return localChips.contains { local in local.operator == chip.operator && local.value == value }
  }

  /// the whole query: chips, then the free text.
  public static func queryText(_ chips: [SearchChip], free: String) -> String {
    (chips.map(formatChip) + [JavaScriptText.trim(free)])
      .filter { part in !part.isEmpty }
      .joined(separator: " ")
  }

  /// a chip as Gmail is asked for it.
  ///
  /// our `is:pinned` is Gmail's `is:starred`, and `is:done` (out of the inbox) is `-in:inbox`, so
  /// `-is:done` is `in:inbox`. Any other chip is as it is.
  public static func gmailChip(_ chip: SearchChip) -> SearchChip {
    let value = chip.value.lowercased()
    if chip.operator == "is" && value == "pinned" {
      return SearchChip(operator: chip.operator, value: "starred", negated: chip.negated)
    } else if chip.operator == "is" && value == "done" {
      return SearchChip(operator: "in", value: "inbox", negated: !chip.negated)
    } else {
      return chip
    }
  }

  /// gmail's `q` for a query's chips and free text: our local chips left out, and `-in:inbox`
  /// too, since a snoozed thread stays in Gmail's inbox and the list's filter keeps it; the rest
  /// as ``gmailChip(_:)`` has them.
  public static func gmailQueryText(_ chips: [SearchChip], free: String) -> String {
    queryText(
      chips.filter { chip in !isLocalChip(chip) && !outOfInbox(chip) }.map(gmailChip), free: free)
  }

  private static func outOfInbox(_ chip: SearchChip) -> Bool {
    chip.operator == "in" && chip.value.lowercased() == "inbox" && chip.negated
  }

  /// split search field text into chips and free text, aware of the cursor (a UTF-16 offset).
  ///
  /// An operator token becomes a chip once it is finished: it has a value, any quote is closed,
  /// and the cursor is not inside or touching it (so a chip forms when the user types the space
  /// after it, or moves away). Groups (`(…)`, `{…}`), `OR` and unknown operators stay text, and so
  /// does an operator right before or after a top-level `OR`. Each chip is taken out with the
  /// whitespace after it (or before it, at the end). With `cursor` nil every finished operator
  /// becomes a chip and there is no context. With `tags` (the search field), a finished `#tag`
  /// becomes a chip too (``tokenChip(_:tags:)``); a query read for searching leaves it in the
  /// free text.
  ///
  /// ```swift
  /// Search.parseQuery("from:maya hello", cursor: 15)
  /// // chips [from:maya], free "hello", cursor 5, context .operatorName("hello", 0..<5)
  /// ```
  public static func parseQuery(_ text: String, cursor: Int?, tags: Bool = false) -> ParsedQuery {
    let units = SearchText.units(text)
    let tokens = tokenize(text)
    var chips: [SearchChip] = []
    var removed: [(start: Int, end: Int)] = []
    for (index, token) in tokens.enumerated() {
      let chip = tokenChip(token, tags: tags)
      let touching = cursor.map { at in at >= token.start && at <= token.end } ?? false
      let previous = index > 0 ? tokens[index - 1] : nil
      let next = index + 1 < tokens.count ? tokens[index + 1] : nil
      let besideOr = previous?.text == "OR" || next?.text == "OR"
      guard let chip, !touching, !besideOr else { continue }
      chips.append(chip)
      var start = token.start
      var end = token.end
      if let next {
        end = next.start
      } else if end < units.count {
        end = units.count
      } else {
        start = max(previous?.end ?? 0, removed.last?.end ?? 0)
      }
      removed.append((start, end))
    }
    var free = ""
    var at = 0
    var freeCursor = cursor ?? 0
    for (start, end) in removed {
      free += SearchText.slice(units, at, start)
      at = end
      guard let cursor else { continue }
      if cursor >= end {
        freeCursor -= end - start
      } else if cursor > start {
        freeCursor -= cursor - start
      }
    }
    free += SearchText.slice(units, at)
    return ParsedQuery(
      chips: chips, free: free, cursor: cursor == nil ? SearchText.length(free) : freeCursor,
      context: cursor == nil ? nil : completionContext(free, cursor: freeCursor))
  }

  /// what the token under the cursor completes to (see ``parseQuery(_:cursor:tags:)``).
  public static func completionContext(_ text: String, cursor: Int) -> SearchCompletionContext? {
    guard
      let token = tokenize(text).first(where: { candidate in
        cursor >= candidate.start && cursor <= candidate.end
      })
    else {
      return .operatorName(prefix: "", negated: false, start: cursor, end: cursor)
    }
    let tokenUnits = SearchText.units(token.text)
    let typed = SearchText.units(SearchText.slice(tokenUnits, 0, cursor - token.start))
    let negated = typed.first == SearchText.minus
    let body = negated ? Array(typed.dropFirst()) : typed
    let colon = SearchText.indexOf(body, SearchText.colon)
    if colon < 0 {
      if !body.allSatisfy(SearchText.isNameUnit) {
        return nil
      } else {
        let tokenColon = SearchText.indexOf(tokenUnits, SearchText.colon)
        return .operatorName(
          prefix: JavaScriptText.string(body), negated: negated, start: token.start,
          end: tokenColon < 0 ? token.end : token.start + tokenColon + 1)
      }
    }
    guard
      let searchOperator = SearchOperator(rawValue: SearchText.slice(body, 0, colon).lowercased())
    else { return nil }
    var prefix = Array(body[(colon + 1)...])
    if prefix.first == SearchText.quote { prefix.removeFirst() }
    if prefix.contains(where: isQuoteOrBracket) { return nil }
    var value = Array(tokenUnits[(SearchText.indexOf(tokenUnits, SearchText.colon) + 1)...])
    if value.first == SearchText.quote { value.removeFirst() }
    return .value(
      operator: searchOperator, prefix: JavaScriptText.string(prefix),
      value: JavaScriptText.string(value), negated: negated, start: token.start, end: token.end)
  }

  /// whether the token under the cursor is an operator with nothing after its colon (`in:`,
  /// `-from:`, `subject:"`), so Enter completes a suggestion there instead of searching.
  public static func awaitsValue(_ context: SearchCompletionContext?) -> Bool {
    if case .value(_, _, let value, _, _, _) = context {
      value.isEmpty
    } else {
      false
    }
  }

  /// the free text with the operator `context` stands on taken out, for searching an unfinished
  /// query.
  public static func withoutOperator(_ free: String, context: SearchCompletionContext) -> String {
    let units = SearchText.units(free)
    let before = SearchText.trimEnd(SearchText.slice(units, 0, context.start))
    let after = SearchText.trimStart(SearchText.slice(units, context.end))
    return before.isEmpty || after.isEmpty ? before + after : "\(before) \(after)"
  }

  private static func startsWithFolded(_ text: String, _ prefix: String) -> Bool {
    JavaScriptText.startsWith(text.lowercased(), prefix.lowercased())
  }

  private static func fixed(_ values: [String], _ prefix: String) -> [SearchCandidate] {
    values.filter { value in startsWithFolded(value, prefix) }
      .map { value in SearchCandidate(label: value, value: value, detail: nil) }
  }

  /// a label name as Gmail's `label:` takes it: lower-case, spaces and `/` as `-`.
  public static func labelQueryValue(_ name: String) -> String {
    SearchText.replaceRuns(JavaScriptText.trim(name).lowercased(), with: "-") { scalar in
      JavaScriptText.isWhitespace(scalar) || scalar == "/"
    }
  }

  private static func labelCandidates(_ labels: [String], _ prefix: String) -> [SearchCandidate] {
    let folded = prefix.lowercased()
    return
      labels
      .filter { name in
        startsWithFolded(labelQueryValue(name), folded)
          || SearchText.split(name.lowercased()) { scalar in
            JavaScriptText.isWhitespace(scalar) || scalar == "/"
          }
          .contains { part in JavaScriptText.startsWith(part, folded) }
      }
      .prefix(maxHookCandidates)
      .map { name in SearchCandidate(label: name, value: labelQueryValue(name), detail: nil) }
  }

  private static func contactCandidates(_ contacts: [Mailbox], _ prefix: String)
    -> [SearchCandidate]
  {
    let folded = JavaScriptText.trim(prefix.lowercased())
    return
      contacts
      .filter { contact in
        startsWithFolded(contact.email, folded) || startsWithFolded(contact.name, folded)
          || SearchText.split(contact.name.lowercased(), where: JavaScriptText.isWhitespace)
            .contains { part in JavaScriptText.startsWith(part, folded) }
      }
      .prefix(maxHookCandidates)
      .map { contact in
        SearchCandidate(
          label: contact.name.isEmpty ? contact.email : contact.name, value: contact.email,
          detail: contact.name.isEmpty ? nil : contact.email)
      }
  }

  /// the calendar date `days` before today in `timeZone`, as Gmail's `yyyy/mm/dd`.
  public static func dateDaysAgo(now: Int64, timeZone: TimeZone, days: Int) -> String {
    var zoned = Calendar(identifier: .gregorian)
    zoned.timeZone = timeZone
    let today = zoned.dateComponents(
      [.year, .month, .day], from: Date(timeIntervalSince1970: Double(now) / 1000))
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let midnight = utc.date(
      from: DateComponents(year: today.year, month: today.month, day: today.day))!
    let date = utc.date(byAdding: .day, value: -days, to: midnight)!
    let parts = utc.dateComponents([.year, .month, .day], from: date)
    return
      "\(parts.year!)/\(Format.zeroPad(parts.month!))/\(Format.zeroPad(parts.day!))"
  }

  /// completions for a context, matched by case-insensitive prefix.
  ///
  /// Operators by name (only ``commonOperators`` before a letter is typed), fixed values for
  /// `in:`, `is:`, `has:`, `category:`, sizes and ages, date shortcuts (today, yesterday, last
  /// week as concrete `yyyy/mm/dd` dates in the options' zone) for `after:`/`before:`, and the
  /// caller's labels and contacts (at most ``maxHookCandidates``, in the caller's order).
  public static func completions(
    _ context: SearchCompletionContext, options: SearchCompletionOptions
  ) -> [SearchCandidate] {
    let prefix = context.prefix
    guard case .value(let searchOperator, _, _, _, _, _) = context else {
      let offered = prefix.isEmpty ? commonOperators : operators
      return offered.filter { candidate in startsWithFolded(candidate.rawValue, prefix) }
        .map { candidate in
          SearchCandidate(
            label: "\(candidate.rawValue):", value: "\(candidate.rawValue):",
            detail: operatorDetail(candidate))
        }
    }
    switch searchOperator {
    case .inMailbox: return fixed(inValues, prefix)
    case .isState: return fixed(isValues, prefix)
    case .has: return fixed(hasValues, prefix)
    case .category: return fixed(categoryValues, prefix)
    case .larger, .smaller, .size: return fixed(sizeValues, prefix)
    case .olderThan, .newerThan:
      return ageValues.filter { age in
        startsWithFolded(age.value, prefix) || startsWithFolded(age.label, prefix)
      }
      .map { age in SearchCandidate(label: age.label, value: age.value, detail: nil) }
    case .after, .before:
      return dateShortcuts.map { shortcut in
        let value = dateDaysAgo(now: options.now, timeZone: options.timeZone, days: shortcut.days)
        return SearchCandidate(label: shortcut.label, value: value, detail: value)
      }
      .filter { candidate in
        startsWithFolded(candidate.label, prefix) || startsWithFolded(candidate.value, prefix)
      }
    case .label: return labelCandidates(options.labels, prefix)
    default:
      return contactOperators.contains(searchOperator)
        ? contactCandidates(options.contacts, prefix) : []
    }
  }

  /// put a candidate into the free text.
  ///
  /// An operator replaces the name being typed (cursor after the colon); a value replaces the
  /// token with the finished chip text and a space, cursor after the space, so the next
  /// ``parseQuery(_:cursor:tags:)`` turns it into a chip.
  public static func applyCompletion(
    _ text: String, context: SearchCompletionContext, candidate: SearchCandidate
  ) -> SearchEdit {
    let units = SearchText.units(text)
    let before = SearchText.slice(units, 0, context.start)
    let after = SearchText.slice(units, context.end)
    let minus = context.negated ? "-" : ""
    guard case .value(let searchOperator, _, _, let negated, _, _) = context else {
      let insert = minus + candidate.value
      return SearchEdit(
        text: before + insert + after,
        cursor: SearchText.length(before) + SearchText.length(insert))
    }
    let chip = formatChip(
      SearchChip(operator: searchOperator.rawValue, value: candidate.value, negated: negated))
    let space = after.utf16.first.map(SearchText.isSpace) == true ? "" : " "
    return SearchEdit(
      text: before + chip + space + after,
      cursor: SearchText.length(before) + SearchText.length(chip) + 1)
  }

  /// backspace on a chip: take it out of the chips and put its text at the start of the free
  /// text, cursor at its end (so it stays text until the cursor leaves it).
  public static func unchip(_ chips: [SearchChip], index: Int, free: String) -> UnchippedQuery {
    guard chips.indices.contains(index) else {
      return UnchippedQuery(chips: chips, free: free, cursor: 0)
    }
    let text = formatChip(chips[index])
    let rest = SearchText.trimStart(free)
    var kept = chips
    kept.remove(at: index)
    return UnchippedQuery(
      chips: kept, free: rest.isEmpty ? text : "\(text) \(rest)", cursor: SearchText.length(text))
  }
}
