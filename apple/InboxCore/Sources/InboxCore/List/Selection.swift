// selecting several threads in a list and acting on them together. Ported from
// shared/src/selection.ts; runs shared/testdata/selection-fixtures.json.

/// a selected thread's snooze status where it is listed.
public enum SelectedThreadStatus: String, Sendable, Hashable, Codable {
  /// snoozed.
  case snoozed
  /// snoozed, and the snooze lapsed.
  case lapsed
  /// not snoozed.
  case none
}

/// a selected thread as the selection bar's actions see it.
public struct SelectedThread: Sendable, Hashable, Codable {
  /// gmail thread id.
  public let id: String
  /// the labels of all its messages.
  public let labelIds: [String]
  /// its snooze status where it is listed.
  public let status: SelectedThreadStatus

  /// a selected thread.
  public init(id: String, labelIds: [String], status: SelectedThreadStatus) {
    self.id = id
    self.labelIds = labelIds
    self.status = status
  }
}

/// a toggle the bar offers for the whole set: what it does, and the threads it changes.
public struct SetToggle: Sendable, Hashable, Codable {
  /// whether it turns the state on (pin, mark unread, report spam) rather than off.
  public let on: Bool
  /// the threads it changes.
  public let ids: [String]
}

/// what each of the selection bar's actions does to the selected threads.
public struct SelectionPlan: Sendable, Hashable, Codable {
  /// threads Done takes out of the inbox.
  public let done: [String]
  /// snoozed threads Wake now brings back.
  public let wake: [String]
  /// pin: pins the unpinned ones, or unpins all when every one is pinned.
  public let pin: SetToggle
  /// mark read: reads the unread ones, or marks all unread when none is.
  public let unread: SetToggle
  /// spam: reports the ones not in spam, or takes all out when every one is.
  public let spam: SetToggle
}

/// a selected todo as the selection bar's actions see it.
public struct SelectedTodo: Sendable, Hashable, Codable {
  /// todo id.
  public let id: String
  /// whether it is done.
  public let done: Bool
  /// whether it is pinned.
  public let pinned: Bool

  /// a selected todo.
  public init(id: String, done: Bool, pinned: Bool) {
    self.id = id
    self.done = done
    self.pinned = pinned
  }
}

/// pin across selected threads and todos together, and what it changes in each.
public struct MixedPin: Sendable, Hashable, Codable {
  /// whether it pins (some thread or todo isn't pinned) rather than unpins.
  public let on: Bool
  /// the threads it changes.
  public let threads: [String]
  /// the todos it changes.
  public let todos: [String]
}

/// delete across selected threads and todos together, and what it changes in each.
public struct MixedDelete: Sendable, Hashable, Codable {
  /// whether it moves the threads out of the trash to the inbox rather than deleting.
  public let untrash: Bool
  /// the threads it moves to the trash, or out of it.
  public let threads: [String]
  /// the todos it deletes.
  public let todos: [String]
}

/// what Done, Snooze, Pin and Delete do to selected todos, beside the selected threads.
public struct TodoSelectionPlan: Sendable, Hashable, Codable {
  /// todos Done marks done.
  public let done: [String]
  /// todos Snooze snoozes.
  public let snooze: [String]
  /// pin across threads and todos.
  public let pin: MixedPin
  /// delete across threads and todos.
  public let delete: MixedDelete
}

/// whether every, some or none of the selected threads carry a label.
public enum LabelChoiceState: String, Sendable, Hashable, Codable {
  /// every one carries it.
  case all
  /// some carry it.
  case some
  /// none carries it.
  case none
}

/// one label's state across the selected threads, and what choosing it changes.
public struct LabelChoice: Sendable, Hashable, Codable {
  /// whether every, some or none of the threads carry it.
  public let state: LabelChoiceState
  /// threads choosing it adds it to.
  public let add: [String]
  /// threads choosing it removes it from.
  public let remove: [String]
}

/// an action the selection bar applies to every selected thread.
public enum SetAction: String, Sendable, Hashable, Codable, CaseIterable {
  /// done.
  case done
  /// snooze.
  case snooze
  /// wake now.
  case wake
  /// pin.
  case pin
  /// mark read or unread.
  case unread
  /// spam.
  case spam
  /// label.
  case label
  /// category.
  case category
}

/// whether the selection ends once an action is applied to it, or stays for the next one.
public enum SelectionAfter: String, Sendable, Hashable, Codable {
  /// the selection ends.
  case clear
  /// the selection stays.
  case keep
}

/// an action the selection bar can offer.
public enum SelectionAction: String, Sendable, Hashable, Codable {
  /// done.
  case done
  /// snooze.
  case snooze
  /// wake now.
  case wake
  /// pin.
  case pin
  /// label.
  case label
  /// move.
  case move
  /// category.
  case category
  /// mark read.
  case read
  /// spam.
  case spam
  /// move to inbox.
  case inbox
  /// delete.
  case delete
}

/// an action the selection's bottom bar offers on a phone.
public enum SelectionBarAction: String, Sendable, Hashable, Codable {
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
  /// label.
  case label
  /// mark read.
  case read
  /// spam.
  case spam
  /// delete.
  case delete
}

/// the selection's actions on a phone's bottom bar: its slots, then its More menu.
public struct SelectionBar: Sendable, Hashable, Codable {
  /// the slots, left to right: Done (or Move to inbox), Snooze (or Wake now), Pin, Label.
  public let bar: [SelectionBarAction]
  /// the More menu, top to bottom: a displaced Done or Snooze, Mark read, Spam, Delete.
  public let more: [SelectionBarAction]

  /// a selection bar.
  public init(bar: [SelectionBarAction], more: [SelectionBarAction]) {
    self.bar = bar
    self.more = more
  }
}

/// one label chosen for selected threads and todos together: its state across them, and what
/// choosing it writes.
public struct SelectionLabelChoice: Sendable, Hashable {
  /// whether every thread carries it and every todo's text names it, some do, or none.
  public let state: LabelChoiceState
  /// threads choosing it puts it on.
  public let add: [String]
  /// threads choosing it takes it off.
  public let remove: [String]
  /// todos whose text choosing it changes, with their new text.
  public let edits: [TodoTextEdit]
  /// whether there are todos and the label's name can't be a tag, so they keep their text.
  public let untaggable: Bool

  /// a selection label choice.
  public init(
    state: LabelChoiceState, add: [String], remove: [String], edits: [TodoTextEdit],
    untaggable: Bool
  ) {
    self.state = state
    self.add = add
    self.remove = remove
    self.edits = edits
    self.untaggable = untaggable
  }
}

/// what the selection's bars offer, and how its toggles read.
public struct SelectionOffer: Sendable, Hashable, Codable {
  /// the actions that would change something, as ``Selection/selectionBar(_:)`` places them.
  public let available: [SelectionBarAction]
  /// whether Pin pins (rather than unpins).
  public let pinOn: Bool
  /// whether Mark read marks unread (rather than read).
  public let unreadOn: Bool
  /// whether Spam reports spam (rather than taking it out).
  public let spamOn: Bool
  /// whether Delete moves threads out of the trash to the inbox.
  public let untrash: Bool

  /// a selection offer.
  public init(
    available: [SelectionBarAction], pinOn: Bool, unreadOn: Bool, spamOn: Bool, untrash: Bool
  ) {
    self.available = available
    self.pinOn = pinOn
    self.unreadOn = unreadOn
    self.spamOn = spamOn
    self.untrash = untrash
  }
}

/// selection rules for several threads and todos acted on together.
public enum Selection {
  private static let inbox = "INBOX"
  private static let starred = "STARRED"
  private static let unreadLabel = "UNREAD"
  private static let spamLabel = "SPAM"
  private static let trash = "TRASH"

  // every action ends the selection but Label, whose sheet ends it on closing once anything
  // changed.
  private static let keeps: Set<SetAction> = [.label]

  // in bar order.
  private static let threadActions: [SelectionAction] = [
    .wake, .snooze, .pin, .label, .move, .category, .read, .spam, .delete, .inbox, .done,
  ]
  private static let todoActions: [SelectionAction] = [.snooze, .pin, .label, .delete, .done]

  // the More menu's order, top to bottom.
  private static let barMore: [SelectionBarAction] = [.done, .snooze, .read, .spam, .delete]

  // the order the selection's actions are offered in.
  private static let offerOrder: [SelectionBarAction] = [
    .done, .inbox, .snooze, .wake, .pin, .label, .read, .spam, .delete,
  ]

  /// select `id`, or unselect it when it already is; a newly selected id goes last.
  public static func toggleSelected(_ selected: [String], _ id: String) -> [String] {
    if selected.contains(id) {
      return selected.filter { other in other != id }
    } else {
      return selected + [id]
    }
  }

  /// shift-click: select every id from `anchor` to `id` in list `order`, keeping what was selected.
  ///
  /// Without an anchor in the list, or with `id` not in it, it toggles `id` alone.
  public static func selectRange(
    _ selected: [String], order: [String], anchor: String?, id: String
  ) -> [String] {
    guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id)
    else { return toggleSelected(selected, id) }
    let range = order[min(from, to)...max(from, to)]
    return selected + range.filter { other in !selected.contains(other) }
  }

  /// the selected ids still shown in the list, in the order they were selected.
  public static func keepShown(_ selected: [String], shown: [String]) -> [String] {
    let listed = Set(shown)
    return selected.filter { id in listed.contains(id) }
  }

  /// whether the selection ends once an action is applied to it, or stays: every action ends it,
  /// but Label stays for more choices while its sheet is open, and the sheet ends it on closing.
  public static func selectionAfter(_ action: SetAction) -> SelectionAfter {
    keeps.contains(action) ? .keep : .clear
  }

  /// what each of the selection bar's actions would do to `threads`.
  public static func selectionPlan(_ threads: [SelectedThread]) -> SelectionPlan {
    func ids(_ list: [SelectedThread]) -> [String] { list.map(\.id) }
    let unpinned = threads.filter { thread in !thread.labelIds.contains(starred) }
    let unread = threads.filter { thread in thread.labelIds.contains(unreadLabel) }
    let notSpam = threads.filter { thread in !thread.labelIds.contains(spamLabel) }
    return SelectionPlan(
      done: ids(
        notSpam.filter { thread in thread.labelIds.contains(inbox) || thread.status != .none }),
      wake: ids(threads.filter { thread in thread.status == .snoozed }),
      pin: unpinned.isEmpty
        ? SetToggle(on: false, ids: ids(threads)) : SetToggle(on: true, ids: ids(unpinned)),
      unread: unread.isEmpty
        ? SetToggle(on: true, ids: ids(threads)) : SetToggle(on: false, ids: ids(unread)),
      spam: notSpam.isEmpty
        ? SetToggle(on: false, ids: ids(threads)) : SetToggle(on: true, ids: ids(notSpam)))
  }

  /// `labelId` across `threads`; choosing it adds it to all unless all carry it, then removes it.
  public static func labelChoice(_ threads: [SelectedThread], labelId: String) -> LabelChoice {
    let carrying = threads.filter { thread in thread.labelIds.contains(labelId) }
    if !threads.isEmpty && carrying.count == threads.count {
      return LabelChoice(state: .all, add: [], remove: carrying.map(\.id))
    } else {
      return LabelChoice(
        state: carrying.isEmpty ? .none : .some,
        add: threads.filter { thread in !thread.labelIds.contains(labelId) }.map(\.id),
        remove: [])
    }
  }

  /// the category every one of `threads` is in, or nil when they differ (or none is given).
  public static func selectionCategory(_ threads: [SelectedThread]) -> String? {
    let categories = Set(threads.map { thread in Categories.threadCategory(thread.labelIds) })
    return categories.count == 1 ? categories.first : nil
  }

  /// what Done, Snooze, Pin and Delete do to `todos` selected with `threads`; Done and Snooze leave
  /// a done todo alone, while Pin takes it as it takes an archived thread.
  ///
  /// Delete moves the threads not in the trash there and deletes every todo; with every thread in
  /// the trash and no todo it moves them back to the inbox instead.
  public static func todoSelectionPlan(
    _ threads: [SelectedThread], todos: [SelectedTodo]
  ) -> TodoSelectionPlan {
    let openIds = todos.filter { todo in !todo.done }.map(\.id)
    let unpinnedThreads = threads.filter { thread in !thread.labelIds.contains(starred) }
    let unpinnedTodos = todos.filter { todo in !todo.pinned }
    let pin =
      !unpinnedThreads.isEmpty || !unpinnedTodos.isEmpty
      ? MixedPin(on: true, threads: unpinnedThreads.map(\.id), todos: unpinnedTodos.map(\.id))
      : MixedPin(on: false, threads: threads.map(\.id), todos: todos.map(\.id))
    let untrashed = threads.filter { thread in !thread.labelIds.contains(trash) }
    let remove =
      !threads.isEmpty && untrashed.isEmpty && todos.isEmpty
      ? MixedDelete(untrash: true, threads: threads.map(\.id), todos: [])
      : MixedDelete(untrash: false, threads: untrashed.map(\.id), todos: todos.map(\.id))
    return TodoSelectionPlan(done: openIds, snooze: openIds, pin: pin, delete: remove)
  }

  /// pick row `key` of a selected bundle open in the list, whose rows there are `bundleRows` in
  /// list order: the bundle is unselected by the caller, and its other rows are selected in its
  /// place, after what already was.
  public static func pickInBundle(_ selected: [String], bundleRows: [String], key: String)
    -> [String]
  {
    selected.filter { other in other != key }
      + bundleRows.filter { other in other != key && !selected.contains(other) }
  }

  /// whether every one of `shown` is selected (and there is at least one).
  public static func allSelected(_ selected: [String], shown: [String]) -> Bool {
    !shown.isEmpty && shown.allSatisfy { id in selected.contains(id) }
  }

  /// select all: every one of `shown`, in list order; or none when all already are.
  public static func selectAll(_ selected: [String], shown: [String]) -> [String] {
    allSelected(selected, shown: shown) ? [] : shown
  }

  /// the actions the selection bar offers for `threads` selected threads and `todos` selected
  /// todos: each kind's own, or only those both support when the selection mixes them.
  public static func selectionActions(threads: Int, todos: Int) -> [SelectionAction] {
    if threads > 0 && todos > 0 {
      return threadActions.filter { action in todoActions.contains(action) }
    } else if threads > 0 {
      return threadActions
    } else if todos > 0 {
      return todoActions
    } else {
      return []
    }
  }

  /// where the phone's bottom bar puts each of `available` (the actions that would change
  /// something), the same for threads, todos or both: its slots hold Done, Snooze, Pin and Label,
  /// Move to inbox taking Done's slot and Wake now Snooze's wherever they apply, and a slot whose
  /// action is missing drops out; Mark read, Spam and Delete go in its More menu, after a Done or
  /// Snooze so displaced.
  public static func selectionBar(_ available: [SelectionBarAction]) -> SelectionBar {
    func has(_ action: SelectionBarAction) -> Bool { available.contains(action) }
    let first: SelectionBarAction? = has(.inbox) ? .inbox : has(.done) ? .done : nil
    let second: SelectionBarAction? = has(.wake) ? .wake : has(.snooze) ? .snooze : nil
    let bar = [first, second, has(.pin) ? .pin : nil, has(.label) ? .label : nil]
      .compactMap { action in action }
    return SelectionBar(
      bar: bar, more: barMore.filter { action in has(action) && !bar.contains(action) })
  }

  /// the label `label` across `threads` (Gmail labels) and `todos` (a `#tag` in their text naming
  /// it).
  ///
  /// Checked when every thread carries it and every todo's text names it, when choosing it takes
  /// it off all of them; otherwise it goes on those without it, threads and todos alike, todos that
  /// all name it already keeping their text (``labelChoice(_:labelId:)``,
  /// ``LabelTagRules/labelTagChoice(_:labelName:)``). When its name can't be a tag the todos keep
  /// their text and the threads alone decide.
  public static func selectionLabelChoice(
    _ threads: [SelectedThread], todos: [(id: String, text: String)],
    label: (id: String, name: String)
  ) -> SelectionLabelChoice {
    let threadChoice = labelChoice(threads, labelId: label.id)
    let tagChoice = LabelTagRules.labelTagChoice(todos, labelName: label.name)
    let untaggable = tagChoice.untaggable
    // todos that can't take the label count for nothing: the threads alone say how it reads.
    let tagged = untaggable ? 0 : todos.count
    let threadsAll = threads.isEmpty || threadChoice.state == .all
    let todosAll = tagged == 0 || tagChoice.state == .all
    if threads.count + tagged > 0 && threadsAll && todosAll {
      return SelectionLabelChoice(
        state: .all, add: [], remove: threadChoice.remove, edits: tagChoice.edits,
        untaggable: untaggable)
    } else {
      let none = threadChoice.state == .none && tagChoice.state == .none
      return SelectionLabelChoice(
        state: none ? .none : .some, add: threadChoice.add, remove: [],
        edits: todosAll ? [] : tagChoice.edits, untaggable: untaggable)
    }
  }

  /// what the selection offers for `threads` and `todos` (a selected bundle's loaded ones among
  /// them).
  ///
  /// Threads and todos together get what both take (``selectionActions(threads:todos:)``), and
  /// each action only where it would change one of them. Pin pins when something isn't pinned, or
  /// `bundlePins` (a selected bundle's Pin all would pin, as when Gmail has more of it than were
  /// fetched).
  public static func selectionOffer(
    _ threads: [SelectedThread], todos: [SelectedTodo], bundlePins: Bool
  ) -> SelectionOffer {
    let offered = selectionActions(threads: threads.count, todos: todos.count)
    func offers(_ action: SelectionAction) -> Bool { offered.contains(action) }
    let plan = selectionPlan(threads)
    let todoPlan = todoSelectionPlan(threads, todos: todos)
    let inbox = ViewFilterRules.inboxPlan(
      threads.map { thread in
        (
          id: thread.id,
          thread: FilteredThread(labelIds: thread.labelIds, snoozed: thread.status == .snoozed)
        )
      })
    let shown: [SelectionBarAction: Bool] = [
      .done: offers(.done) && inbox.done.count + todoPlan.done.count > 0,
      .inbox: offers(.inbox) && !inbox.inbox.isEmpty,
      .snooze: offers(.snooze) && (!threads.isEmpty || !todoPlan.snooze.isEmpty),
      .wake: offers(.wake) && !plan.wake.isEmpty,
      .pin: offers(.pin) && todoPlan.pin.threads.count + todoPlan.pin.todos.count > 0,
      .label: offers(.label),
      .read: offers(.read),
      .spam: offers(.spam),
      .delete: offers(.delete)
        && todoPlan.delete.threads.count + todoPlan.delete.todos.count > 0,
    ]
    return SelectionOffer(
      available: offerOrder.filter { action in shown[action] ?? false },
      pinOn: todoPlan.pin.on || bundlePins, unreadOn: plan.unread.on, spamOn: plan.spam.on,
      untrash: todoPlan.delete.untrash)
  }
}
