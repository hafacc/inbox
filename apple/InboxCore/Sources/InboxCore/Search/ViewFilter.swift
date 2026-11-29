import Foundation

/// a list as its filter sees it.
public enum FilteredView: Sendable, Hashable, Codable {
  /// the inbox.
  case inbox
  /// snoozed threads.
  case snoozed
  /// threads out of the inbox.
  case done
  /// sent mail.
  case sent
  /// drafts.
  case drafts
  /// spam.
  case spam
  /// trash.
  case trash
  /// a label's threads.
  case label(labelId: String)
  /// a search's threads.
  case search(query: String)

  private enum CodingKeys: String, CodingKey {
    case kind, labelId, query
  }

  /// decode a view from its `kind`-tagged JSON.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "inbox": self = .inbox
    case "snoozed": self = .snoozed
    case "done": self = .done
    case "sent": self = .sent
    case "drafts": self = .drafts
    case "spam": self = .spam
    case "trash": self = .trash
    case "label": self = .label(labelId: try container.decode(String.self, forKey: .labelId))
    case "search": self = .search(query: try container.decode(String.self, forKey: .query))
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: container, debugDescription: "Unknown view \(kind)")
    }
  }

  /// encode a view as `kind`-tagged JSON.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .inbox: try container.encode("inbox", forKey: .kind)
    case .snoozed: try container.encode("snoozed", forKey: .kind)
    case .done: try container.encode("done", forKey: .kind)
    case .sent: try container.encode("sent", forKey: .kind)
    case .drafts: try container.encode("drafts", forKey: .kind)
    case .spam: try container.encode("spam", forKey: .kind)
    case .trash: try container.encode("trash", forKey: .kind)
    case .label(let labelId):
      try container.encode("label", forKey: .kind)
      try container.encode(labelId, forKey: .labelId)
    case .search(let query):
      try container.encode("search", forKey: .kind)
      try container.encode(query, forKey: .query)
    }
  }
}

/// whether snoozed threads show in a list.
public enum SnoozedRule: String, Sendable, Hashable, Codable {
  /// only snoozed threads.
  case only
  /// no snoozed threads.
  case never
  /// either.
  case either
}

/// whether a list's threads must be in the inbox (INBOX and not snoozed).
public enum InboxRule: String, Sendable, Hashable, Codable {
  /// in the inbox.
  case inside = "in"
  /// out of the inbox.
  case outside = "out"
  /// either.
  case either
}

/// what a list's threads must and mustn't carry.
public struct ViewFilter: Sendable, Hashable {
  /// labels a thread must carry.
  public let requires: [String]
  /// labels a thread mustn't carry.
  public let excludes: [String]
  /// whether snoozed threads show.
  public let snoozed: SnoozedRule
  /// whether threads must be in the inbox, out of it, or either.
  public let inbox: InboxRule

  /// make a filter.
  public init(requires: [String], excludes: [String], snoozed: SnoozedRule, inbox: InboxRule) {
    self.requires = requires
    self.excludes = excludes
    self.snoozed = snoozed
    self.inbox = inbox
  }
}

/// a thread as a filter sees it.
public struct FilteredThread: Sendable, Hashable, Codable {
  /// the labels of all its messages.
  public let labelIds: [String]
  /// whether it is snoozed now.
  public let snoozed: Bool

  /// make a thread.
  public init(labelIds: [String], snoozed: Bool) {
    self.labelIds = labelIds
    self.snoozed = snoozed
  }
}

/// the inbox action a thread offers.
public enum InboxAction: String, Sendable, Hashable, Codable {
  /// done.
  case done
  /// move to inbox.
  case inbox
}

/// done and Move to inbox across selected threads: the ids each acts on.
public struct InboxPlan: Sendable, Hashable, Codable {
  /// ids Done acts on.
  public let done: [String]
  /// ids Move to inbox acts on.
  public let inbox: [String]
}

/// an action an open thread offers.
public enum ThreadAction: String, Sendable, Hashable, Codable, CaseIterable {
  /// done.
  case done
  /// move to inbox.
  case inbox
  /// snooze.
  case snooze
  /// wake now.
  case wake
  /// pin.
  case pin
  /// unpin.
  case unpin
  /// label.
  case label
  /// add todo.
  case addTodo
  /// edit todo.
  case editTodo
  /// mark important.
  case important
  /// mark not important.
  case unimportant
  /// mark read.
  case read
  /// mark unread.
  case unread
  /// report spam.
  case spam
  /// not spam.
  case notSpam
  /// delete.
  case delete
  /// move to inbox from the trash.
  case untrash
  /// filter mail like this.
  case filter
}

/// the todo action an open thread offers.
public enum ThreadTodoAction: String, Sendable, Hashable, Codable {
  /// add a todo.
  case add
  /// edit its own todo.
  case edit
}

/// what an open thread's actions look at.
public struct ThreadActionState: Sendable, Hashable, Codable {
  /// the labels of all its messages.
  public let labelIds: [String]
  /// whether it is snoozed now.
  public let snoozed: Bool
  /// whether any of its messages is unread.
  public let unread: Bool
  /// the todo action, or nil while todos are off.
  public let todo: ThreadTodoAction?
  /// whether a sender is known to filter mail like it by.
  public let hasSender: Bool

  /// make a state.
  public init(
    labelIds: [String], snoozed: Bool, unread: Bool, todo: ThreadTodoAction?, hasSender: Bool
  ) {
    self.labelIds = labelIds
    self.snoozed = snoozed
    self.unread = unread
    self.todo = todo
    self.hasSender = hasSender
  }
}

/// where a phone shows an open thread's actions.
public struct ThreadActionPlaces: Sendable, Hashable, Codable {
  /// the bottom bar's slots, left to right: Done or Move to inbox, Snooze, Pin or Unpin, Label.
  public let bar: [ThreadAction]
  /// the bar's More menu, top to bottom: Add or Edit todo, Mark read or unread, Report spam or
  /// Not spam, Delete or Move to inbox.
  public let more: [ThreadAction]
  /// the marker beside the subject: Mark important or not.
  public let marker: ThreadAction?
  /// the line above the messages: Wake now and Filter mail like this.
  public let line: [ThreadAction]
}

/// which threads a list shows by its own filter (`shared/src/view-filter.ts`), and the actions an
/// open thread offers.
public enum ViewFilterRules {
  private static let inboxLabel = "INBOX"
  private static let spamLabel = "SPAM"
  private static let trashLabel = "TRASH"
  private static let hidden = [spamLabel, trashLabel]

  private static let searchLabels: [String: String] = [
    "in:spam": spamLabel,
    "in:trash": trashLabel,
    "in:sent": "SENT",
    "in:draft": "DRAFT",
    "in:drafts": "DRAFT",
    "is:starred": "STARRED",
    "is:pinned": "STARRED",
    "is:unread": "UNREAD",
    "is:important": "IMPORTANT",
  ]

  /// whether a query has `(){}` or a whole-word `OR` or `AND`, as `/[(){}]|\bOR\b|\bAND\b/`.
  private static func groups(_ query: String) -> Bool {
    let units = SearchText.units(query)
    let brackets: Set<UInt16> = [0x28, 0x29, 0x7B, 0x7D]
    if units.contains(where: brackets.contains) { return true }
    for word in ["OR", "AND"] {
      let wordUnits = SearchText.units(word)
      var start = 0
      while start + wordUnits.count <= units.count {
        let end = start + wordUnits.count
        if units[start..<end].elementsEqual(wordUnits)
          && (start == 0 || !SearchText.isWordUnit(units[start - 1]))
          && (end == units.count || !SearchText.isWordUnit(units[end]))
        {
          return true
        }
        start += 1
      }
    }
    return false
  }

  /// the filter of `view`.
  ///
  /// A search is read from its plain top-level terms that name labels (`is:starred` or
  /// `is:pinned`, `label:name` through `labelIdOf`, each possibly negated with `-`, and `is:done`,
  /// which is out of Gmail's inbox), `in:inbox`, which keeps the threads the Inbox shows (in
  /// Gmail's inbox and not snoozed), and `-in:inbox` the others (snoozed ones included); other
  /// terms leave it unfiltered on them, and grouping (`OR`, parentheses, braces) leaves only spam
  /// and trash out. Spam and trash are left out of every list but their own and a search that
  /// asks for them (`in:spam`, `in:trash`, `in:anywhere`).
  public static func viewFilter(
    _ view: FilteredView, labelIdOf: (String) -> String? = { _ in nil }
  ) -> ViewFilter {
    switch view {
    case .inbox:
      ViewFilter(requires: [inboxLabel], excludes: hidden, snoozed: .never, inbox: .either)
    case .snoozed:
      ViewFilter(requires: [], excludes: hidden, snoozed: .only, inbox: .either)
    case .done:
      ViewFilter(requires: [], excludes: [inboxLabel] + hidden, snoozed: .never, inbox: .either)
    case .sent:
      ViewFilter(requires: ["SENT"], excludes: hidden, snoozed: .either, inbox: .either)
    case .drafts:
      ViewFilter(requires: ["DRAFT"], excludes: hidden, snoozed: .either, inbox: .either)
    case .spam:
      ViewFilter(requires: [spamLabel], excludes: [], snoozed: .either, inbox: .either)
    case .trash:
      ViewFilter(requires: [trashLabel], excludes: [], snoozed: .either, inbox: .either)
    case .label(let labelId):
      ViewFilter(requires: [labelId], excludes: hidden, snoozed: .either, inbox: .either)
    case .search(let query):
      searchFilter(query, labelIdOf: labelIdOf)
    }
  }

  private static func searchFilter(_ query: String, labelIdOf: (String) -> String?) -> ViewFilter {
    let terms = SearchText.split(JavaScriptText.trim(query), where: JavaScriptText.isWhitespace)
      .filter { term in !term.isEmpty }
    let anywhere = terms.contains { term in term.lowercased() == "in:anywhere" }
    var requires: [String] = []
    var excludes: [String] = []
    let add = { (label: String, labels: inout [String]) in
      if !labels.contains(label) { labels.append(label) }
    }
    var snoozed = SnoozedRule.either
    var inbox = InboxRule.either
    if !groups(query) {
      for term in terms {
        let negated = JavaScriptText.startsWith(term, "-")
        let bare = (negated ? SearchText.slice(term, 1) : term).lowercased()
        if bare == "in:snoozed" || bare == "is:snoozed" {
          snoozed = negated ? .never : .only
          continue
        }
        if bare == "in:inbox" {
          let wanted: InboxRule = negated ? .outside : .inside
          if inbox != .either && inbox != wanted {
            // `in:inbox -in:inbox` keeps nothing.
            add(inboxLabel, &requires)
            add(inboxLabel, &excludes)
          }
          inbox = wanted
          continue
        }
        if bare == "is:done" {
          if negated {
            add(inboxLabel, &requires)
          } else {
            add(inboxLabel, &excludes)
          }
          continue
        }
        let label =
          JavaScriptText.startsWith(bare, "label:")
          ? labelIdOf(SearchText.slice(bare, SearchText.length("label:"))) : searchLabels[bare]
        guard let label else { continue }
        if negated {
          add(label, &excludes)
        } else {
          add(label, &requires)
        }
      }
    }
    if !anywhere {
      for label in hidden where !requires.contains(label) {
        add(label, &excludes)
      }
    }
    return ViewFilter(requires: requires, excludes: excludes, snoozed: snoozed, inbox: inbox)
  }

  /// whether `thread` belongs in a list with `filter`.
  public static func keepsThread(_ filter: ViewFilter, _ thread: FilteredThread) -> Bool {
    if filter.snoozed == .only && !thread.snoozed { return false }
    if filter.snoozed == .never && thread.snoozed { return false }
    if filter.inbox != .either {
      let inInbox = thread.labelIds.contains(inboxLabel) && !thread.snoozed
      if inInbox != (filter.inbox == .inside) { return false }
    }
    return filter.requires.allSatisfy(thread.labelIds.contains)
      && !filter.excludes.contains(where: thread.labelIds.contains)
  }

  /// whether an action that turns `before` into `after` takes the thread's row out of a list.
  public static func actionRemoves(
    _ filter: ViewFilter, before: FilteredThread, after: FilteredThread
  ) -> Bool {
    keepsThread(filter, before) && !keepsThread(filter, after)
  }

  /// the inbox action a thread's row, header and the selection bar offer: Done for one in the
  /// inbox or snoozed, Move to inbox for one that is neither (none in spam or trash).
  public static func inboxAction(_ thread: FilteredThread) -> InboxAction? {
    if thread.labelIds.contains(spamLabel) || thread.labelIds.contains(trashLabel) {
      nil
    } else if thread.labelIds.contains(inboxLabel) || thread.snoozed {
      .done
    } else {
      .inbox
    }
  }

  /// done and Move to inbox across selected threads: the ids each acts on.
  public static func inboxPlan(_ threads: [(id: String, thread: FilteredThread)]) -> InboxPlan {
    InboxPlan(
      done: threads.filter { entry in inboxAction(entry.thread) == .done }.map { entry in entry.id
      },
      inbox: threads.filter { entry in inboxAction(entry.thread) == .inbox }
        .map { entry in entry.id })
  }

  /// the actions an open thread offers, in order: every action a thread takes anywhere else.
  ///
  /// Done or Move to inbox (see ``inboxAction(_:)``), Snooze, Wake now for a snoozed thread, Pin
  /// or Unpin, Label, Add or Edit todo, Mark important or not, Mark read or unread, Report spam
  /// or Not spam, Delete (Move to inbox from the trash), and Filter mail like this.
  public static func threadActions(_ state: ThreadActionState) -> [ThreadAction] {
    var actions: [ThreadAction] = []
    if let inbox = inboxAction(FilteredThread(labelIds: state.labelIds, snoozed: state.snoozed)) {
      actions.append(inbox == .done ? .done : .inbox)
    }
    actions.append(.snooze)
    if state.snoozed { actions.append(.wake) }
    actions.append(state.labelIds.contains("STARRED") ? .unpin : .pin)
    actions.append(.label)
    if state.todo == .add {
      actions.append(.addTodo)
    } else if state.todo == .edit {
      actions.append(.editTodo)
    }
    actions.append(state.labelIds.contains("IMPORTANT") ? .unimportant : .important)
    actions.append(state.unread ? .read : .unread)
    actions.append(state.labelIds.contains(spamLabel) ? .notSpam : .spam)
    actions.append(state.labelIds.contains(trashLabel) ? .untrash : .delete)
    if state.hasSender { actions.append(.filter) }
    return actions
  }

  private static let lineActions: [ThreadAction] = [.wake, .filter]
  private static let barActions: [ThreadAction] = [.done, .inbox, .snooze, .pin, .unpin, .label]
  private static let moreActions: [ThreadAction] = [
    .addTodo, .editTodo, .read, .unread, .spam, .notSpam, .delete, .untrash,
  ]

  /// where a phone shows each of `actions` (from ``threadActions(_:)``).
  ///
  /// Mark important as a marker beside the subject, Wake now and Filter mail like this on the
  /// line above the messages, Done (Move to inbox), Snooze, Pin (Unpin) and Label on the bottom
  /// bar, the selection's slots, and Add or Edit todo, Mark read or unread, Report spam (Not spam)
  /// and Delete (Move to inbox from the trash) in the bar's More menu. Where Done has no place
  /// (spam, trash) the bar has one slot fewer.
  public static func threadActionPlaces(_ actions: [ThreadAction]) -> ThreadActionPlaces {
    let marker = actions.first { action in action == .important || action == .unimportant }
    return ThreadActionPlaces(
      bar: barActions.filter(actions.contains), more: moreActions.filter(actions.contains),
      marker: marker, line: actions.filter(lineActions.contains))
  }

  /// what an email row offers of `actions` beside its swipes, in its context menu: Label, Pin or
  /// Unpin, Delete (Move to inbox from the trash) and Report spam (Not spam in spam).
  public static func rowHoldActions(_ actions: [ThreadAction]) -> [ThreadAction] {
    [ThreadAction.label, .pin, .unpin, .delete, .untrash, .spam, .notSpam].filter(actions.contains)
  }
}
