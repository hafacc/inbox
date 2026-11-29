import InboxCore
import SwiftUI

/// one action on a thread, todo, bundle, link or the selection, as a menu, a bar or a swipe offers
/// it.
struct ItemAction: Identifiable {
  /// what tells it apart from the others offered with it.
  var id: String
  /// its name.
  var label: String
  /// the SF Symbol it shows.
  var symbol: String
  /// whether it deletes or reports, drawn in red in menus.
  var destructive = false
  /// runs it.
  var run: @MainActor () -> Void

  /// it as a button for a menu or a bar.
  var button: some View {
    Button(role: destructive ? .destructive : nil, action: run) {
      Label(label, systemImage: symbol)
    }
  }
}

/// actions split between a bar's own buttons and its More menu.
struct ActionGroups {
  /// the bar's buttons.
  var bar: [ItemAction]
  /// the More menu's.
  var more: [ItemAction]
}

/// a thread's actions (`ViewFilterRules.threadActions`) as the open thread's bar, its More menu,
/// and its row's and subject's context menus offer them.
@MainActor
struct ThreadMenu {
  /// the session's mail.
  var model: MailModel
  /// the thread, by id.
  var threadId: String
  /// what rows ask of the screen.
  var actions: ListActions
  /// the newest received message's sender, whom Filter mail like this starts from.
  var sender: String?
  /// opens Filter mail like this for a sender; nil leaves it out.
  var onFilter: ((String) -> Void)?
  /// leaves the open thread after an action that takes it away; nil on a row.
  var close: (() -> Void)?

  /// the actions the thread offers, in the order of `ViewFilterRules.threadActions`.
  var offered: [ThreadAction] {
    Self.offered(model: model, threadId: threadId, hasSender: sender != nil)
  }

  /// the actions thread `threadId` offers, in the order of `ViewFilterRules.threadActions`,
  /// given whether its newest sender is known.
  static func offered(model: MailModel, threadId: String, hasSender: Bool) -> [ThreadAction] {
    guard let summary = model.rowSummary(threadId) else { return [] }
    let todo: ThreadTodoAction? =
      model.account.settings.showTodos ? (model.rowEmailTodo(threadId) == nil ? .add : .edit) : nil
    return ViewFilterRules.threadActions(
      ThreadActionState(
        labelIds: summary.labelIds.sorted(), snoozed: model.rowSnooze(threadId).isSnoozed,
        unread: summary.unread, todo: todo, hasSender: hasSender))
  }

  /// where each action shows on the open thread (`ViewFilterRules.threadActionPlaces`).
  var places: ThreadActionPlaces { ViewFilterRules.threadActionPlaces(offered) }

  /// every action the thread offers, in groups: moving it, marking it, then reporting or
  /// deleting it.
  var groups: [[ItemAction]] {
    let all = offered
    let moves: Set<ThreadAction> = [.done, .inbox, .snooze, .wake]
    let ends: Set<ThreadAction> = [.spam, .notSpam, .delete, .untrash]
    return [
      all.filter(moves.contains).compactMap(item),
      all.filter { !moves.contains($0) && !ends.contains($0) }.compactMap(item),
      all.filter(ends.contains).compactMap(item),
    ].filter { !$0.isEmpty }
  }

  /// the open thread's bar: Done, Snooze, Pin and Label (or what takes their places), then More
  /// with Add or Edit todo, Mark read or unread, Spam and Delete.
  var bar: ActionGroups {
    let places = places
    return ActionGroups(bar: places.bar.compactMap(item), more: places.more.compactMap(item))
  }

  private func leave() { close?() }

  /// `action` as a menu or bar item; nil for one with no item here.
  func item(_ action: ThreadAction) -> ItemAction? {
    let id = threadId
    let model = model
    let actions = actions
    let snoozed = model.rowSnooze(id).isSnoozed
    let key = action.rawValue
    switch action {
    case .done:
      return ItemAction(id: key, label: "Done", symbol: "checkmark") {
        model.done(id)
        leave()
      }
    case .inbox, .untrash:
      return ItemAction(id: key, label: "Move to inbox", symbol: "tray.and.arrow.down") {
        model.moveToInbox(id)
        leave()
      }
    case .snooze:
      return ItemAction(id: key, label: snoozed ? "Change snooze time" : "Snooze", symbol: "clock")
      {
        actions.snooze(.thread(id, title: model.rowSummary(id)?.shownSubject ?? ""))
      }
    case .wake:
      return ItemAction(id: key, label: "Wake now", symbol: "alarm") { model.wake(id) }
    case .pin:
      return ItemAction(id: key, label: "Pin", symbol: "pin") { model.setPinned([id], true) }
    case .unpin:
      return ItemAction(id: key, label: "Unpin", symbol: "pin.slash") {
        model.setPinned([id], false)
      }
    case .label:
      return ItemAction(id: key, label: "Label", symbol: "tag") { actions.label(id) }
    case .addTodo, .editTodo:
      let opensThread = close == nil
      return ItemAction(
        id: key, label: action == .addTodo ? "Add todo" : "Edit todo",
        symbol: action == .addTodo ? "checkmark.circle.badge.plus" : "pencil"
      ) {
        // a row's todo is written in its open thread.
        if opensThread { actions.open(id) }
        model.startEmailTodo(id)
      }
    case .important:
      return ItemAction(id: key, label: "Mark important", symbol: "flag") {
        model.setImportant(id, true)
      }
    case .unimportant:
      return ItemAction(id: key, label: "Mark not important", symbol: "flag.slash") {
        model.setImportant(id, false)
      }
    case .read:
      return ItemAction(id: key, label: "Mark read", symbol: "envelope.open") {
        model.setUnread([id], false)
      }
    case .unread:
      return ItemAction(id: key, label: "Mark unread", symbol: "envelope.badge") {
        model.markUnread(id)
        leave()
      }
    case .spam:
      return ItemAction(id: key, label: "Report spam", symbol: "exclamationmark.octagon") {
        model.reportSpam(id)
        leave()
      }
    case .notSpam:
      return ItemAction(id: key, label: "Not spam", symbol: "checkmark.shield") {
        model.setSpam([id], false)
        leave()
      }
    case .delete:
      return ItemAction(id: key, label: "Delete", symbol: "trash", destructive: true) {
        model.trash(id)
        leave()
      }
    case .filter:
      if let sender, let onFilter {
        return ItemAction(
          id: key, label: "Filter mail like this", symbol: "line.3.horizontal.decrease"
        ) {
          onFilter(sender)
        }
      } else {
        return nil
      }
    }
  }
}

/// a context menu's actions in groups, divided by lines.
struct ActionMenuItems: View {
  /// the groups, each a section.
  var groups: [[ItemAction]]

  var body: some View {
    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
      Section {
        ForEach(group) { action in action.button }
      }
    }
  }
}
