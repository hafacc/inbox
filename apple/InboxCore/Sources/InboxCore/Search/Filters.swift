import Foundation

/// how a Gmail filter's `size` compares.
public enum SizeComparison: String, Sendable, Hashable, Codable {
  /// larger than `size`.
  case larger
  /// smaller than `size`.
  case smaller
  /// not said.
  case unspecified
}

/// `criteria` of a Gmail API `Filter` resource.
public struct GmailFilterCriteria: Sendable, Hashable, Codable {
  /// sender text.
  public let from: String?
  /// recipient text.
  public let to: String?
  /// subject text.
  public let subject: String?
  /// "Has the words": Gmail search text.
  public let query: String?
  /// "Doesn't have": Gmail search text.
  public let negatedQuery: String?
  /// only messages with an attachment.
  public let hasAttachment: Bool?
  /// leave out chats.
  public let excludeChats: Bool?
  /// bytes.
  public let size: Int?
  /// how `size` compares.
  public let sizeComparison: SizeComparison?

  /// make criteria; fields left out are absent.
  public init(
    from: String? = nil, to: String? = nil, subject: String? = nil, query: String? = nil,
    negatedQuery: String? = nil, hasAttachment: Bool? = nil, excludeChats: Bool? = nil,
    size: Int? = nil, sizeComparison: SizeComparison? = nil
  ) {
    self.from = from
    self.to = to
    self.subject = subject
    self.query = query
    self.negatedQuery = negatedQuery
    self.hasAttachment = hasAttachment
    self.excludeChats = excludeChats
    self.size = size
    self.sizeComparison = sizeComparison
  }

  /// whether no field is set.
  public var isEmpty: Bool {
    self == GmailFilterCriteria()
  }
}

/// `action` of a Gmail API `Filter` resource.
public struct GmailFilterAction: Sendable, Hashable, Codable {
  /// label ids added.
  public let addLabelIds: [String]?
  /// label ids removed.
  public let removeLabelIds: [String]?
  /// a verified forwarding address.
  public let forward: String?

  /// make an action; fields left out are absent.
  public init(addLabelIds: [String]? = nil, removeLabelIds: [String]? = nil, forward: String? = nil)
  {
    self.addLabelIds = addLabelIds
    self.removeLabelIds = removeLabelIds
    self.forward = forward
  }
}

/// a Gmail API `Filter` resource.
public struct GmailFilter: Sendable, Hashable, Codable {
  /// gmail's id, absent before it is created.
  public let id: String?
  /// what it matches.
  public let criteria: GmailFilterCriteria?
  /// what it does.
  public let action: GmailFilterAction?

  /// make a filter.
  public init(
    id: String? = nil, criteria: GmailFilterCriteria? = nil, action: GmailFilterAction? = nil
  ) {
    self.id = id
    self.criteria = criteria
    self.action = action
  }
}

/// what a filter editor row matches, in the order rows are listed.
public enum FilterField: String, Sendable, Hashable, Codable, CaseIterable {
  /// the sender.
  case from
  /// a recipient.
  case to
  /// the subject.
  case subject
  /// search words it has.
  case hasWords
  /// search words it doesn't have.
  case doesNotHave
  /// its size.
  case size
  /// whether it has an attachment.
  case hasAttachment
}

/// how a row matches: `contains` for text fields, `larger`/`smaller` for size, `is` for has
/// attachment.
public enum FilterRowOperator: String, Sendable, Hashable, Codable {
  /// text contains the value.
  case contains
  /// size is larger.
  case larger
  /// size is smaller.
  case smaller
  /// has an attachment.
  case isTrue = "is"
}

/// one condition in the filter editor.
public struct FilterRow: Sendable, Hashable, Codable {
  /// what it matches.
  public let field: FilterField
  /// how it matches.
  public let `operator`: FilterRowOperator
  /// text; for size a number with an optional unit (`5MB`, `500KB`, `1200` bytes); empty for has
  /// attachment.
  public let value: String

  /// make a row.
  public init(field: FilterField, operator: FilterRowOperator, value: String) {
    self.field = field
    self.operator = `operator`
    self.value = value
  }
}

/// how a condition group's rows combine.
public enum ConditionMatch: String, Sendable, Hashable, Codable {
  /// all must match.
  case matchAll = "all"
  /// any may match.
  case matchAny = "any"
  /// none may match.
  case matchNone = "not"
}

/// rows that must all match, any match, or none match.
public struct ConditionGroup: Sendable, Hashable, Codable {
  /// how the rows combine.
  public let match: ConditionMatch
  /// its conditions, in order.
  public let rows: [FilterRow]

  /// make a group.
  public init(match: ConditionMatch, rows: [FilterRow]) {
    self.match = match
    self.rows = rows
  }
}

/// the editor's conditions: groups (all of which must hold), or raw search text when they don't
/// parse.
public enum FilterConditions: Sendable, Hashable, Codable {
  /// condition groups.
  case rows([ConditionGroup])
  /// raw search text.
  case raw(String)

  private enum CodingKeys: String, CodingKey {
    case kind, groups, query
  }

  /// decode conditions from their `kind`-tagged JSON.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if try container.decode(String.self, forKey: .kind) == "raw" {
      self = .raw(try container.decode(String.self, forKey: .query))
    } else {
      self = .rows(try container.decode([ConditionGroup].self, forKey: .groups))
    }
  }

  /// encode conditions as `kind`-tagged JSON.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .rows(let groups):
      try container.encode("rows", forKey: .kind)
      try container.encode(groups, forKey: .groups)
    case .raw(let query):
      try container.encode("raw", forKey: .kind)
      try container.encode(query, forKey: .query)
    }
  }
}

/// whether a filter marks mail important.
public enum ImportantChoice: String, Sendable, Hashable, Codable {
  /// always (add `IMPORTANT`).
  case always
  /// never (remove `IMPORTANT`).
  case never
}

/// what a filter does.
///
/// One label at most; ids Gmail uses but the editor doesn't show are kept.
public struct FilterActions: Sendable, Hashable, Codable {
  /// user label id (`Label_…`) to add, or nil.
  public let labelId: String?
  /// skip the inbox (remove `INBOX`).
  public let archive: Bool
  /// remove `UNREAD`.
  public let markRead: Bool
  /// add `STARRED`.
  public let star: Bool
  /// never send to spam (remove `SPAM`).
  public let neverSpam: Bool
  /// always or never important, or nil to leave it to Gmail.
  public let important: ImportantChoice?
  /// delete (add `TRASH`).
  public let trash: Bool
  /// forwarding address, or nil.
  public let forward: String?
  /// other label ids added, such as `CATEGORY_SOCIAL` or extra user labels.
  public let otherAddLabelIds: [String]
  /// other label ids removed.
  public let otherRemoveLabelIds: [String]

  /// make actions; nothing chosen by default.
  public init(
    labelId: String? = nil, archive: Bool = false, markRead: Bool = false, star: Bool = false,
    neverSpam: Bool = false, important: ImportantChoice? = nil, trash: Bool = false,
    forward: String? = nil, otherAddLabelIds: [String] = [], otherRemoveLabelIds: [String] = []
  ) {
    self.labelId = labelId
    self.archive = archive
    self.markRead = markRead
    self.star = star
    self.neverSpam = neverSpam
    self.important = important
    self.trash = trash
    self.forward = forward
    self.otherAddLabelIds = otherAddLabelIds
    self.otherRemoveLabelIds = otherRemoveLabelIds
  }
}

/// the whole filter editor.
public struct FilterEditor: Sendable, Hashable, Codable {
  /// what it matches.
  public let conditions: FilterConditions
  /// what it does.
  public let actions: FilterActions

  /// make an editor state.
  public init(conditions: FilterConditions, actions: FilterActions) {
    self.conditions = conditions
    self.actions = actions
  }
}

/// label ids a filter adds and removes, for applying it to mail already there.
public struct FilterLabelChanges: Sendable, Hashable, Codable {
  /// label ids added.
  public let add: [String]
  /// label ids removed.
  public let remove: [String]
}

/// gmail filters and the filter editor's rows and actions (`shared/src/filters.ts`).
public enum Filters {
  /// fields a row can match, in the order rows are listed.
  public static let filterFields: [FilterField] = FilterField.allCases

  /// actions with nothing chosen.
  public static let noActions = FilterActions()

  private static let kilobyte = 1024
  private static let megabyte = 1024 * 1024

  private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
    ("0"..."9").contains(scalar)
  }

  /// a size row's value in bytes (`5MB`, `5 mb`, `500KB`, `1200`), or nil when it isn't one.
  public static func parseSize(_ value: String) -> Int? {
    let scalars = Array(JavaScriptText.trim(value).unicodeScalars)
    var index = 0
    while index < scalars.count, isDigit(scalars[index]) { index += 1 }
    if index == 0 { return nil }
    if index < scalars.count, scalars[index] == "." {
      let fraction = index + 1
      var end = fraction
      while end < scalars.count, isDigit(scalars[end]) { end += 1 }
      if end > fraction { index = end }
    }
    let number = String(String.UnicodeScalarView(scalars[..<index]))
    var unitStart = index
    while unitStart < scalars.count, JavaScriptText.isWhitespace(scalars[unitStart]) {
      unitStart += 1
    }
    let unit = String(String.UnicodeScalarView(scalars[unitStart...])).lowercased()
    guard ["", "b", "byte", "bytes", "k", "kb", "m", "mb"].contains(unit),
      let amount = Double(number)
    else { return nil }
    let scale = unit.hasPrefix("m") ? megabyte : unit.hasPrefix("k") ? kilobyte : 1
    return Int(exactly: (amount * Double(scale) + 0.5).rounded(.down))
  }

  /// bytes as a size row's value: `5MB`, `500KB`, else bytes.
  public static func formatSize(_ bytes: Int) -> String {
    if bytes > 0 && bytes % megabyte == 0 {
      "\(bytes / megabyte)MB"
    } else if bytes > 0 && bytes % kilobyte == 0 {
      "\(bytes / kilobyte)KB"
    } else {
      String(bytes)
    }
  }

  private static func searchSize(_ bytes: Int) -> String {
    bytes > 0 && bytes % megabyte == 0 ? "\(bytes / megabyte)M" : String(bytes)
  }

  /// what's wrong with a row, or nil when it can be saved.
  public static func rowError(_ row: FilterRow) -> String? {
    if row.field == .hasAttachment {
      nil
    } else if JavaScriptText.trim(row.value).isEmpty {
      "Enter a value"
    } else if row.field == .size && parseSize(row.value) == nil {
      "Enter a size like 5MB"
    } else {
      nil
    }
  }

  private static func isOneQuoted(_ text: String) -> Bool {
    let units = SearchText.units(text)
    return units.count >= 2 && units.first == SearchText.quote && units.last == SearchText.quote
      && !units.dropFirst().dropLast().contains(SearchText.quote)
  }

  private static func grouped(_ value: String) -> String {
    let trimmed = JavaScriptText.trim(value)
    let hasSpace = trimmed.utf16.contains(where: SearchText.isSpace)
    return hasSpace && !isOneQuoted(trimmed) ? "(\(trimmed))" : trimmed
  }

  private static func without(_ value: String) -> String {
    let trimmed = JavaScriptText.trim(value)
    return Search.tokenize(trimmed).count > 1 ? "-{\(trimmed)}" : "-\(trimmed)"
  }

  private static func rowTerm(_ row: FilterRow) -> String {
    switch row.field {
    case .from, .to, .subject:
      "\(row.field.rawValue):\(grouped(row.value))"
    case .hasWords:
      grouped(row.value)
    case .doesNotHave:
      without(row.value)
    case .size:
      "\(row.operator == .smaller ? "smaller" : "larger"):\(searchSize(parseSize(row.value) ?? 0))"
    case .hasAttachment:
      "has:attachment"
    }
  }

  private static func negatedTerm(_ term: String) -> String {
    JavaScriptText.startsWith(term, "-") ? SearchText.slice(term, 1) : "-\(term)"
  }

  /// criteria for the editor's conditions, as Gmail's own editor writes them where it can.
  ///
  /// Raw text goes to `query`. Otherwise the first row of each field in the "all" groups fills
  /// the structured fields (`from`, `to`, `subject`, `query` for has words, `negatedQuery` for
  /// doesn't have, `size` with `sizeComparison`, `hasAttachment`); further rows of a field, "any"
  /// groups (`{a b}`) and "not" groups (`-a -b`) are added to `query` as search text. Rows with a
  /// ``rowError(_:)`` are left out.
  public static func conditionsToCriteria(_ conditions: FilterConditions) -> GmailFilterCriteria {
    let groups: [ConditionGroup]
    switch conditions {
    case .raw(let raw):
      let query = JavaScriptText.trim(raw)
      return query.isEmpty ? GmailFilterCriteria() : GmailFilterCriteria(query: query)
    case .rows(let rows):
      groups = rows
    }
    var from: String?
    var to: String?
    var subject: String?
    var negatedQuery: String?
    var hasAttachment: Bool?
    var size: Int?
    var sizeComparison: SizeComparison?
    var extra: [String] = []
    var seen: Set<FilterField> = []
    var hasWords: String?
    for group in groups {
      let rows = group.rows.filter { row in rowError(row) == nil }
      if group.match != .matchAll {
        let terms = rows.map(rowTerm)
        if group.match == .matchNone {
          extra.append(contentsOf: terms.map(negatedTerm))
        } else if terms.count == 1 {
          extra.append(terms[0])
        } else if terms.count > 1 {
          extra.append("{\(terms.joined(separator: " "))}")
        }
        continue
      }
      for row in rows {
        if !seen.insert(row.field).inserted {
          extra.append(rowTerm(row))
          continue
        }
        let value = JavaScriptText.trim(row.value)
        switch row.field {
        case .from: from = value
        case .to: to = value
        case .subject: subject = value
        case .hasWords: hasWords = value
        case .doesNotHave: negatedQuery = value
        case .size:
          size = parseSize(value) ?? 0
          sizeComparison = row.operator == .smaller ? .smaller : .larger
        case .hasAttachment: hasAttachment = true
        }
      }
    }
    let query = ([hasWords].compactMap { part in part } + extra).joined(separator: " ")
    return GmailFilterCriteria(
      from: from, to: to, subject: subject, query: query.isEmpty ? nil : query,
      negatedQuery: negatedQuery, hasAttachment: hasAttachment, size: size,
      sizeComparison: sizeComparison)
  }

  /// search text that finds what the criteria match, for the live preview and the raw editor.
  public static func criteriaToSearch(_ criteria: GmailFilterCriteria) -> String {
    var parts: [String] = []
    for (field, value) in [
      ("from", criteria.from), ("to", criteria.to), ("subject", criteria.subject),
    ] {
      let trimmed = value.map(JavaScriptText.trim) ?? ""
      if !trimmed.isEmpty { parts.append("\(field):\(grouped(trimmed))") }
    }
    let query = criteria.query.map(JavaScriptText.trim) ?? ""
    if !query.isEmpty {
      let tokens = Search.tokenize(query)
      parts.append(
        tokens.count > 1 && tokens.contains { token in token.text == "OR" } ? "(\(query))" : query)
    }
    let negated = criteria.negatedQuery.map(JavaScriptText.trim) ?? ""
    if !negated.isEmpty { parts.append(without(negated)) }
    if criteria.hasAttachment == true { parts.append("has:attachment") }
    if let size = criteria.size, size > 0 {
      let comparison = criteria.sizeComparison == .smaller ? "smaller" : "larger"
      parts.append("\(comparison):\(searchSize(size))")
    }
    return parts.joined(separator: " ")
  }

  /// search text for the editor's conditions (the live preview).
  public static func conditionsToSearch(_ conditions: FilterConditions) -> String {
    criteriaToSearch(conditionsToCriteria(conditions))
  }

  private static func unwrapped(_ text: String, open: UInt16, close: UInt16) -> String? {
    let units = SearchText.units(text)
    if units.count >= 2, units.first == open, units.last == close {
      let inner = SearchText.slice(units, 1, units.count - 1)
      return Search.tokenize(inner).allSatisfy { token in token.complete }
        ? JavaScriptText.trim(inner) : nil
    } else {
      return nil
    }
  }

  private static let openParen: UInt16 = 0x28
  private static let closeParen: UInt16 = 0x29
  private static let openBrace: UInt16 = 0x7B
  private static let closeBrace: UInt16 = 0x7D

  private static func searchBytes(_ value: String) -> Int? {
    var digits = value
    var scale = 1
    if let last = value.unicodeScalars.last, "kKmM".unicodeScalars.contains(last) {
      digits = String(value.unicodeScalars.dropLast())
      scale = last == "m" || last == "M" ? megabyte : kilobyte
    }
    guard !digits.isEmpty, digits.unicodeScalars.allSatisfy(isDigit), let number = Double(digits)
    else { return nil }
    return Int(exactly: number * Double(scale))
  }

  private static func operatorRow(_ term: String) -> FilterRow? {
    guard let parts = SearchText.operatorTerm(SearchText.units(term)) else { return nil }
    let value = parts.value
    switch parts.name.lowercased() {
    case "from", "to", "subject":
      return FilterRow(
        field: FilterField(rawValue: parts.name.lowercased())!, operator: .contains,
        value: unwrapped(value, open: openParen, close: closeParen) ?? value)
    case "larger", "smaller", "size":
      if let bytes = searchBytes(value) {
        return FilterRow(
          field: .size, operator: parts.name.lowercased() == "smaller" ? .smaller : .larger,
          value: formatSize(bytes))
      } else {
        return nil
      }
    case "has":
      return value.lowercased() == "attachment"
        ? FilterRow(field: .hasAttachment, operator: .isTrue, value: "") : nil
    default:
      return nil
    }
  }

  private static func termRows(_ texts: [String]) -> [FilterRow]? {
    var rows: [FilterRow] = []
    for text in texts {
      if text == "OR" || JavaScriptText.startsWith(text, "-")
        || JavaScriptText.startsWith(text, "{")
      {
        return nil
      }
      rows.append(
        operatorRow(text)
          ?? FilterRow(
            field: .hasWords, operator: .contains,
            value: unwrapped(text, open: openParen, close: closeParen) ?? text))
    }
    return rows
  }

  private static func queryRows(_ query: String) -> (all: [FilterRow], others: [ConditionGroup])? {
    let tokens = Search.tokenize(query)
    if tokens.contains(where: { token in !token.complete }) { return nil }
    if tokens.contains(where: { token in token.text == "OR" }) {
      return (
        [FilterRow(field: .hasWords, operator: .contains, value: JavaScriptText.trim(query))], []
      )
    }
    var all: [FilterRow] = []
    var others: [(match: ConditionMatch, rows: [FilterRow])] = []
    var words: [String] = []
    for token in tokens {
      let text = token.text
      if JavaScriptText.startsWith(text, "-") && SearchText.length(text) > 1 {
        let rest = SearchText.slice(text, 1)
        let inner = unwrapped(rest, open: openBrace, close: closeBrace)
        guard
          let rows = termRows(
            inner.map { inner in Search.tokenize(inner).map { token in token.text } } ?? [rest])
        else { return nil }
        if let last = others.last, last.match == .matchNone, inner == nil {
          others[others.count - 1].rows.append(contentsOf: rows)
        } else {
          others.append((.matchNone, rows))
        }
        continue
      }
      if let inner = unwrapped(text, open: openBrace, close: closeBrace) {
        guard let rows = termRows(Search.tokenize(inner).map { token in token.text }) else {
          return nil
        }
        others.append((.matchAny, rows))
        continue
      }
      if let row = operatorRow(text) {
        all.append(row)
      } else {
        words.append(text)
      }
    }
    if !words.isEmpty {
      all.append(
        FilterRow(field: .hasWords, operator: .contains, value: words.joined(separator: " ")))
    }
    return (all, others.map { group in ConditionGroup(match: group.match, rows: group.rows) })
  }

  /// the editor's conditions for a filter's criteria.
  ///
  /// Structured fields and `query` terms become rows (an "all" group in ``filterFields`` order,
  /// then "any" groups for `{…}` and "not" groups for runs of `-term`), or raw search text
  /// (``criteriaToSearch(_:)``) when `query` has an open quote or group, a `{…}` holding
  /// something other than plain terms, or the size comparison is unspecified. A query with a
  /// top-level `OR` stays one has-words row.
  public static func criteriaToConditions(_ criteria: GmailFilterCriteria) -> FilterConditions {
    let raw = FilterConditions.raw(criteriaToSearch(criteria))
    if criteria.size != nil && criteria.sizeComparison == .unspecified { return raw }
    var all: [FilterRow] = []
    for (field, value) in [
      (FilterField.from, criteria.from), (.to, criteria.to), (.subject, criteria.subject),
    ] {
      let trimmed = value.map(JavaScriptText.trim) ?? ""
      if !trimmed.isEmpty {
        all.append(FilterRow(field: field, operator: .contains, value: trimmed))
      }
    }
    let negated = criteria.negatedQuery.map(JavaScriptText.trim) ?? ""
    if !negated.isEmpty {
      if Search.tokenize(negated).contains(where: { token in !token.complete }) { return raw }
      all.append(FilterRow(field: .doesNotHave, operator: .contains, value: negated))
    }
    if let size = criteria.size, size > 0 {
      all.append(
        FilterRow(
          field: .size, operator: criteria.sizeComparison == .smaller ? .smaller : .larger,
          value: formatSize(size)))
    }
    if criteria.hasAttachment == true {
      all.append(FilterRow(field: .hasAttachment, operator: .isTrue, value: ""))
    }
    var others: [ConditionGroup] = []
    let query = criteria.query.map(JavaScriptText.trim) ?? ""
    if !query.isEmpty {
      guard let parsed = queryRows(query) else { return raw }
      all.append(contentsOf: parsed.all)
      others = parsed.others
    }
    let order = { (row: FilterRow) in filterFields.firstIndex(of: row.field) ?? 0 }
    let sorted = SearchText.stableSorted(all) { left, right in order(left) < order(right) }
    return .rows(
      sorted.isEmpty ? others : [ConditionGroup(match: .matchAll, rows: sorted)] + others)
  }

  /// the editor's actions for a filter's action.
  public static func actionFromGmail(_ action: GmailFilterAction) -> FilterActions {
    var labelId: String?
    var star = false
    var important: ImportantChoice?
    var trash = false
    var archive = false
    var markRead = false
    var neverSpam = false
    var otherAdd: [String] = []
    var otherRemove: [String] = []
    for id in action.addLabelIds ?? [] {
      if id == "STARRED" {
        star = true
      } else if id == "IMPORTANT" {
        important = .always
      } else if id == "TRASH" {
        trash = true
      } else if JavaScriptText.startsWith(id, "Label_") && labelId == nil {
        labelId = id
      } else {
        otherAdd.append(id)
      }
    }
    for id in action.removeLabelIds ?? [] {
      if id == "INBOX" {
        archive = true
      } else if id == "UNREAD" {
        markRead = true
      } else if id == "SPAM" {
        neverSpam = true
      } else if id == "IMPORTANT" {
        important = .never
      } else {
        otherRemove.append(id)
      }
    }
    return FilterActions(
      labelId: labelId, archive: archive, markRead: markRead, star: star, neverSpam: neverSpam,
      important: important, trash: trash,
      forward: action.forward.flatMap { forward in forward.isEmpty ? nil : forward },
      otherAddLabelIds: otherAdd, otherRemoveLabelIds: otherRemove)
  }

  /// a filter's action for the editor's actions.
  ///
  /// `addLabelIds`: the label, `STARRED`, `IMPORTANT`, `TRASH`, then the others;
  /// `removeLabelIds`: `INBOX`, `UNREAD`, `SPAM`, `IMPORTANT`, then the others. Empty lists and a
  /// nil forward are left out.
  public static func actionToGmail(_ actions: FilterActions) -> GmailFilterAction {
    var add: [String] = []
    if let labelId = actions.labelId { add.append(labelId) }
    if actions.star { add.append("STARRED") }
    if actions.important == .always { add.append("IMPORTANT") }
    if actions.trash { add.append("TRASH") }
    add.append(contentsOf: actions.otherAddLabelIds)
    var remove: [String] = []
    if actions.archive { remove.append("INBOX") }
    if actions.markRead { remove.append("UNREAD") }
    if actions.neverSpam { remove.append("SPAM") }
    if actions.important == .never { remove.append("IMPORTANT") }
    remove.append(contentsOf: actions.otherRemoveLabelIds)
    return GmailFilterAction(
      addLabelIds: add.isEmpty ? nil : add, removeLabelIds: remove.isEmpty ? nil : remove,
      forward: actions.forward.flatMap { forward in forward.isEmpty ? nil : forward })
  }

  /// label ids a filter adds and removes, for applying it to mail already there.
  public static func labelChanges(_ actions: FilterActions) -> FilterLabelChanges {
    var add: [String] = []
    var remove: [String] = []
    if let labelId = actions.labelId, !labelId.isEmpty { add.append(labelId) }
    if actions.star { add.append("STARRED") }
    if actions.important == .always { add.append("IMPORTANT") }
    if actions.trash { add.append("TRASH") }
    if actions.archive { remove.append("INBOX") }
    if actions.markRead { remove.append("UNREAD") }
    if actions.important == .never { remove.append("IMPORTANT") }
    return FilterLabelChanges(add: add, remove: remove)
  }

  /// load a Gmail filter into the editor.
  public static func filterToEditor(_ filter: GmailFilter) -> FilterEditor {
    FilterEditor(
      conditions: criteriaToConditions(filter.criteria ?? GmailFilterCriteria()),
      actions: actionFromGmail(filter.action ?? GmailFilterAction()))
  }

  /// the Gmail filter to create for the editor's state (an edit is delete + create).
  public static func editorToFilter(_ editor: FilterEditor) -> GmailFilter {
    GmailFilter(
      criteria: conditionsToCriteria(editor.conditions), action: actionToGmail(editor.actions))
  }

  /// whether the editor's filter can be saved: it matches something and does something.
  ///
  /// Leaving the editor keeps a change only then, and drops it otherwise.
  public static func filterIsWhole(_ editor: FilterEditor) -> Bool {
    let criteria = conditionsToCriteria(editor.conditions)
    let action = actionToGmail(editor.actions)
    return !criteria.isEmpty
      && (!(action.addLabelIds ?? []).isEmpty || !(action.removeLabelIds ?? []).isEmpty
        || action.forward != nil)
  }
}
