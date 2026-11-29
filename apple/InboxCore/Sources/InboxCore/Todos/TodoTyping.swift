import Foundation

/// typing not yet saved, undo, and the end of an edit, over the todos Firestore holds
/// (`shared/src/todos/typing.ts`).
public enum TodoTyping {
  /// `stored` with each todo's unsaved `typing` (text by todo id) laid over it.
  ///
  /// Only the text changes, as ``TodoRules/withText(_:text:now:timeZone:)`` makes it, so a change
  /// another device made since (done, pinned, snoozed) holds. A todo no longer stored stays gone.
  public static func withTyping(
    _ stored: [Todo], typing: [String: String], now: Int64, timeZone: TimeZone = .current
  ) -> [Todo] {
    if typing.isEmpty {
      return stored
    } else {
      return stored.map { todo in
        if let text = typing[todo.id] {
          return TodoRules.withText(todo, text: text, now: now, timeZone: timeZone)
        } else {
          return todo
        }
      }
    }
  }

  /// what undoing an action writes back for a todo: `before`, as it was, keeping text typed into
  /// `current` since; a todo no longer live (deleted, nil) comes back as it was.
  public static func undoneTodo(
    _ before: Todo, current: Todo?, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    if let current, current.text != before.text {
      return TodoRules.withText(before, text: current.text, now: now, timeZone: timeZone)
    } else {
      return before
    }
  }

  /// the todo as editing it ends at `now`, its text `startText` when editing began (nil for one
  /// new in this edit).
  ///
  /// Changed text stamps `modifiedAt` and drops a place set by a move, so the row takes its new
  /// place once, as editing ends; a row that woke from a snooze leaves the snooze behind. Saves
  /// made while typing change only the text, so the row holds its place.
  public static func todoEditEnded(
    _ todo: Todo, startText: String?, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    guard let startText, todo.text != startText else { return todo }
    let woke =
      TodoRules.matchesFilter(todo, .active, now: now, timeZone: timeZone)
      && todo.snoozeUntil != nil
    var ended = todo
    ended.modifiedAt = now
    ended.position = nil
    if woke { ended.snoozeUntil = nil }
    return ended
  }
}
