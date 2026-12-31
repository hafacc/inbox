import InboxCore

/// the menu an action key opens on the screen.
enum KeyMenu {
  /// snooze.
  case snooze
  /// labels.
  case label
}

extension MailModel {
  /// carry out an action key (`ListKeys.Command`) on what the list says it acts on.
  ///
  /// that is the open thread, the selection (only as the selection's actions would offer it) or the
  /// focused row (a bundle's threads and todos for a bundle, where only Done and Snooze act), as
  /// Android's `MailState.command`. Returns the menu Snooze and Labels open instead, for the screen
  /// to show.
  func applyKey(_ command: ListKeys.Command, to target: ListTarget) -> KeyMenu? {
    let threads = selectedThreads(target.threads)
    let plan = Selection.selectionPlan(threads)
    let todoPlan = Selection.todoSelectionPlan(threads, todos: selectedTodos(target.todos))
    if target.from == .selection {
      let offered = Selection.selectionActions(
        threads: target.threads.count, todos: target.todos.count)
      guard offered.contains(Self.selectionAction(command)) else { return nil }
    }
    if let bundle = target.bundle {
      switch command {
      case .done:
        doneBundle(bundle, threads: plan.done, todos: target.todos)
        return nil
      case .snooze: return .snooze
      default: return nil
      }
    }
    switch command {
    case .done:
      let inbox = ViewFilterRules.inboxPlan(
        threads.map { thread in
          (
            id: thread.id,
            thread: FilteredThread(labelIds: thread.labelIds, snoozed: thread.status == .snoozed)
          )
        }
      ).inbox
      doneOrMoveToInbox(done: plan.done, inbox: inbox, todos: todoPlan.done)
    case .pin:
      setPinned(todoPlan.pin.threads, todoPlan.pin.on, todos: todoPlan.pin.todos)
    case .spam: setSpam(plan.spam.ids, plan.spam.on)
    case .read: setUnread(target.threads, false)
    case .unread: setUnread(target.threads, true)
    case .snooze: return .snooze
    case .label: return .label
    }
    if target.from == .selection, Selection.selectionAfter(Self.setAction(command)) == .clear {
      selected = []
    }
    return nil
  }

  // the selection's action a key stands for, as Android's `SELECTION_KEY_ACTIONS`.
  private static func selectionAction(_ command: ListKeys.Command) -> SelectionAction {
    switch command {
    case .done: .done
    case .snooze: .snooze
    case .pin: .pin
    case .label: .label
    case .spam: .spam
    case .read, .unread: .read
    }
  }

  private static func setAction(_ command: ListKeys.Command) -> SetAction {
    switch command {
    case .done: .done
    case .snooze: .snooze
    case .pin: .pin
    case .label: .label
    case .spam: .spam
    case .read, .unread: .unread
    }
  }
}
