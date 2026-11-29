import Foundation

/// which todos a search lists: none, every todo, or only those still snoozed.
public enum SearchTodos: String, Sendable, Hashable, Codable {
  /// no todos.
  case none
  /// every todo the query matches.
  case all
  /// only the snoozed todos the query matches.
  case snoozed
}

/// what a search lists.
public struct SearchScope: Sendable, Hashable, Codable {
  /// gmail's `q` for the mail listed, our own chips left out; nil when Gmail lists no mail for it.
  public let gmailQuery: String?
  /// whether Gmail is asked for spam and trash too.
  public let includeSpamTrash: Bool
  /// which todos are listed.
  public let todos: SearchTodos
  /// `is:snoozed`: only threads still snoozed, from the device's snoozes when there is no Gmail
  /// query.
  public let snoozedOnly: Bool

  /// make a scope.
  public init(gmailQuery: String?, includeSpamTrash: Bool, todos: SearchTodos, snoozedOnly: Bool) {
    self.gmailQuery = gmailQuery
    self.includeSpamTrash = includeSpamTrash
    self.todos = todos
    self.snoozedOnly = snoozedOnly
  }
}

/// what a search lists (`shared/src/search-scope.ts`): the mail Gmail is asked for and the todos
/// the device adds.
public enum SearchScopeRules {
  private static let spamOrTrash = ["spam", "trash", "anywhere"]

  private typealias TodoTest = @Sendable (Todo, Int64, TimeZone) -> Bool

  // the chips a todo can be held to (each also negated), by what it must be for each.
  private static let todoChips: [String: TodoTest] = [
    "is:todo": { _, _, _ in true },
    "is:snoozed": { todo, now, zone in TodoRules.isSnoozed(todo, now: now, timeZone: zone) },
    "is:pinned": { todo, _, _ in todo.pinned },
    "is:starred": { todo, _, _ in todo.pinned },
    "is:done": { todo, _, _ in todo.state == .done },
    "in:inbox": { todo, now, zone in
      todo.state != .done && !TodoRules.isSnoozed(todo, now: now, timeZone: zone)
    },
  ]

  private static func todoChipTest(_ chip: SearchChip) -> TodoTest? {
    todoChips["\(chip.operator):\(chip.value.lowercased())"]
  }

  /// `query` as a search runs it: each `#name` word that names one of `labels` becomes that
  /// label's `label:` term.
  ///
  /// A `#name` word (a todo's tag, maybe after `-`) is matched by tag key, so case doesn't
  /// matter. Any other `#name` stays, a tag that only todos carry; the rest of the query is as it
  /// was. The search field, the address and recent searches keep the query as typed; this runs
  /// only where the search does (Gmail's query, ``searchScope(_:)``,
  /// ``searchTodos(_:query:now:labels:timeZone:)``, the list's filter).
  ///
  /// ```swift
  /// SearchScopeRules.searchTagTerms("#Read-Later lunch", labels: labels)
  /// // "label:read-later lunch"
  /// ```
  public static func searchTagTerms<Label: TagNamedLabel>(
    _ query: String, labels: LabelTags<Label>
  ) -> String {
    let units = Array(query.utf16)
    let tokens = Search.tokenize(query)
    var out = ""
    var at = 0
    for (index, token) in tokens.enumerated() {
      let besideOr =
        (index > 0 && tokens[index - 1].text == "OR")
        || (index + 1 < tokens.count && tokens[index + 1].text == "OR")
      guard !besideOr, let chip = Search.tokenChip(token, tags: true),
        chip.operator == Search.tagChip,
        let label = TagIndex.tagLabel(labels, name: chip.value)
      else { continue }
      out +=
        SearchText.slice(units, at, token.start)
        + Search.formatChip(
          SearchChip(
            operator: "label", value: Search.labelQueryValue(label.name), negated: chip.negated))
      at = token.end
    }
    return out + SearchText.slice(units, at)
  }

  /// what a whole search query lists, given the query as it runs (``searchTagTerms(_:labels:)``).
  ///
  /// `is:todo` lists todos and no mail; `is:snoozed` or `in:outbox` with nothing else lists no
  /// mail from Gmail (the device has those); `-is:todo` lists no todos, so on its own it lists all
  /// mail. Todos show only while every chip is one a todo can be held to: `is:todo`,
  /// `is:snoozed`, `is:pinned` (or `is:starred`), `is:done`, `in:inbox` (any of them negated) or
  /// `label:`. A `#tag` word left by ``searchTagTerms(_:labels:)`` names no label, so only todos
  /// carry it and Gmail lists no mail for it; nor for free text that is only `#tag` words joined
  /// by `OR`.
  public static func searchScope(_ query: String) -> SearchScope {
    let parsed = Search.parseQuery(query, cursor: nil)
    let chips = parsed.chips
    let has = { (searchOperator: String, value: String, negated: Bool) in
      chips.contains { chip in
        Search.isLocalChip(chip) && chip.operator == searchOperator
          && chip.value.lowercased() == value && chip.negated == negated
      }
    }
    let todosOnly = has("is", "todo", false)
    let snoozedOnly = has("is", "snoozed", false)
    let outbox = has("in", "outbox", false)
    let mailQuery = Search.gmailQueryText(chips, free: parsed.free)
    let deviceOnly = mailQuery.isEmpty && (snoozedOnly || outbox)
    let tagOnly = !keptTags(parsed.free).isEmpty || tagsJoinedByOr(parsed.free)
    let mailChips = chips.contains { chip in
      chip.operator != "label" && todoChipTest(chip) == nil
    }
    let todos: SearchTodos
    if has("is", "todo", true) || (mailChips && !todosOnly) {
      todos = .none
    } else if snoozedOnly {
      todos = .snoozed
    } else {
      todos = .all
    }
    return SearchScope(
      gmailQuery: todosOnly || deviceOnly || tagOnly ? nil : mailQuery,
      includeSpamTrash: chips.contains { chip in
        chip.operator == "in" && !chip.negated && spamOrTrash.contains(chip.value.lowercased())
      },
      todos: todos,
      snoozedOnly: snoozedOnly)
  }

  /// whether a search asks for todos alone (`is:todo`), as Android's `searchPlan(...).todosOnly`:
  /// its empty list then says no todos match.
  public static func todosOnly(_ query: String) -> Bool {
    Search.parseQuery(query, cursor: nil).chips.contains { chip in
      Search.isLocalChip(chip) && chip.operator == "is" && chip.value.lowercased() == "todo"
        && !chip.negated
    }
  }

  /// whether a search opens the Outbox (`in:outbox`) instead of listing mail, as Android's
  /// `searchPlan(...).outbox`.
  public static func opensOutbox(_ query: String) -> Bool {
    Search.parseQuery(query, cursor: nil).chips.contains { chip in
      Search.isLocalChip(chip) && chip.operator == "in" && chip.value.lowercased() == "outbox"
        && !chip.negated
    }
  }

  /// the todos a search lists at `now`, best match first.
  ///
  /// For `is:snoozed` the snoozed ones, soonest to wake first; otherwise every todo in the All
  /// list's order. Ties keep that order. A `label:` keeps the todos with a tag naming that label
  /// among `labels` (see ``TagIndex/labelTags(_:)``), `-label:` those without. `is:pinned` (or
  /// `is:starred`) keeps the pinned ones, `is:done` the done ones, `in:inbox` those neither done
  /// nor snoozed, and `-is:snoozed` those not snoozed; each negated keeps the others. A `#name`
  /// naming one of `labels` reads as its `label:`; any other `#tag` word keeps the todos with
  /// that tag, a `-#tag` word those without it.
  public static func searchTodos<Label: TagNamedLabel>(
    _ todos: [Todo], query: String, now: Int64, labels: LabelTags<Label>,
    timeZone: TimeZone = .current
  ) -> [Todo] {
    let run = searchTagTerms(query, labels: labels)
    let scope = searchScope(run)
    if scope.todos == .none {
      return []
    } else {
      let kept = matchingText(todos, query: run, labels: labels) { chip, todo in
        todoChipTest(chip).map { test in test(todo, now, timeZone) } ?? true
      }
      let shown = TodoRules.sortForFilter(
        kept, scope.todos == .snoozed ? .snoozed : .all, timeZone: timeZone)
      return TodoList.rankBySearch(shown, query: freeWords(run))
    }
  }

  /// the todos a search lists at `now` when the account has no labels to read tags against.
  public static func searchTodos(
    _ todos: [Todo], query: String, now: Int64, timeZone: TimeZone = .current
  ) -> [Todo] {
    searchTodos(
      todos, query: query, now: now, labels: LabelTags<TagLabel>(), timeZone: timeZone)
  }

  /// the emails a search lists for their todos, by thread id, in the order given.
  ///
  /// Those whose todo's text matches as ``searchTodos(_:query:now:labels:timeZone:)`` reads text
  /// (words, `#tag` and `-#tag` words, `label:` and `-label:`). Whether the email is in the inbox,
  /// snoozed, pinned or done is the email's own, so the list's filter holds those terms to it as
  /// to any thread. None when the search lists no todos.
  public static func searchEmailTodos<Label: TagNamedLabel>(
    _ todos: [EmailTodo], query: String, labels: LabelTags<Label>
  ) -> [String] {
    let run = searchTagTerms(query, labels: labels)
    if searchScope(run).todos == .none {
      return []
    } else {
      let kept = matchingText(todos, query: run, labels: labels) { _, _ in nil }
      return TodoList.rankBySearch(kept, query: freeWords(run)).map { todo in todo.threadId }
    }
  }

  /// the emails a search lists for their todos when the account has no labels to read tags
  /// against.
  public static func searchEmailTodos(_ todos: [EmailTodo], query: String) -> [String] {
    searchEmailTodos(todos, query: query, labels: LabelTags<TagLabel>())
  }

  // the query's free text with its `#tag` and `-#tag` words left out, as todos rank by it.
  private static func freeWords(_ query: String) -> String {
    Search.parseQuery(Search.parseQuery(query, cursor: nil).free, cursor: nil, tags: true).free
  }

  // the keys of the `#tag` words (not negated) in a query's free text.
  private static func keptTags(_ free: String) -> [String] {
    Search.parseQuery(free, cursor: nil, tags: true).chips
      .filter { chip in chip.operator == Search.tagChip && !chip.negated }
      .map { chip in Tags.tagKey(chip.value) }
  }

  // whether free text is only `#tag` words (not negated) joined by `OR`, as `#home OR #work`.
  private static func tagsJoinedByOr(_ free: String) -> Bool {
    let tokens = Search.tokenize(free)
    return tokens.count >= 3 && tokens.count % 2 == 1
      && tokens.enumerated().allSatisfy { index, token in
        if index % 2 == 1 {
          return token.text == "OR"
        } else {
          if let chip = Search.tokenChip(token, tags: true) {
            return chip.operator == Search.tagChip && !chip.negated
          } else {
            return false
          }
        }
      }
  }

  // the items whose text has every `#tag`, lacks every `-#tag` and holds to every chip: `label:`
  // read against the tags, any other by `holds`, which answers nil for a chip it leaves to
  // something else.
  private static func matchingText<Item: TodoTextHolder, Label: TagNamedLabel>(
    _ items: [Item], query: String, labels: LabelTags<Label>,
    holds: (SearchChip, Item) -> Bool?
  ) -> [Item] {
    let parsed = Search.parseQuery(query, cursor: nil)
    let left = Set(
      Search.parseQuery(parsed.free, cursor: nil, tags: true).chips
        .filter { chip in chip.operator == Search.tagChip && chip.negated }
        .map { chip in Tags.tagKey(chip.value) })
    let kept = keptTags(parsed.free)
    let tagsOf = { (item: Item) -> [String] in
      let units = Array(item.text.utf16)
      return Tags.parseTags(item.text).map { span in
        Tags.tagKey(SearchText.slice(units, span.start + 1, span.end))
      }
    }
    let holdsTags = { (item: Item) -> Bool in
      let tags = tagsOf(item)
      return kept.allSatisfy { tag in tags.contains(tag) }
        && tags.allSatisfy { tag in !left.contains(tag) }
    }
    func holdsChip(_ chip: SearchChip, _ item: Item) -> Bool {
      let held =
        chip.operator == "label"
        ? LabelTagRules.namesLabelQuery(item.text, index: labels, value: chip.value)
        : holds(chip, item)
      return held.map { value in value != chip.negated } ?? true
    }
    return items.filter { item in
      holdsTags(item) && parsed.chips.allSatisfy { chip in holdsChip(chip, item) }
    }
  }
}
