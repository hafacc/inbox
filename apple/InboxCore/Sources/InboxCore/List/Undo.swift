// taking back the last action on threads: which labels undo puts back, whether it puts back the
// snooze, merging label changes made one after another, and what the undo pill says. Ported from
// shared/src/undo.ts; runs shared/testdata/undo-fixtures.json.

/// what an undoable action did.
public enum UndoKind: String, Sendable, Hashable, Codable, CaseIterable {
  /// done.
  case done
  /// snooze.
  case snooze
  /// pin or unpin.
  case pin
  /// report spam.
  case spam
  /// not spam.
  case notSpam
  /// move to trash.
  case trash
  /// delete.
  case delete
  /// move between categories.
  case move
  /// change labels.
  case label
  /// mark read.
  case read
  /// mark unread.
  case unread
}

/// labels to add and remove.
public struct UndoChange: Sendable, Hashable, Codable {
  /// labels to add.
  public let add: [String]
  /// labels to remove.
  public let remove: [String]
}

/// undo rules for actions on threads.
public enum Undo {
  // the labels done, snooze, pin, spam and trash touch.
  private static let undoableLabels = ["INBOX", "STARRED", "SPAM", "TRASH"]
  private static let unread = "UNREAD"

  /// the labels undo puts back for an action that changed `touched` (label changes and moves).
  public static func undoLabels(_ kind: UndoKind, touched: [String]) -> [String] {
    switch kind {
    case .label, .move:
      var seen = Set<String>()
      return touched.filter { label in seen.insert(label).inserted }
    case .read, .unread:
      return [unread]
    default:
      return undoableLabels
    }
  }

  /// the change that takes a thread's labels from `current` back to `before`, for the labels in
  /// `restore`.
  public static func undoChange(before: [String], current: [String], restore: [String])
    -> UndoChange
  {
    UndoChange(
      add: restore.filter { label in before.contains(label) && !current.contains(label) },
      remove: restore.filter { label in !before.contains(label) && current.contains(label) })
  }

  /// whether undoing the action writes each thread's snooze back as it was.
  public static func restoresSnooze(_ kind: UndoKind) -> Bool {
    kind == .done || kind == .snooze || kind == .spam || kind == .trash
  }

  /// the threads a label change's undo holds when it follows another label change still on
  /// offer: each thread as it was before the earlier one, then the threads only the later one
  /// touched.
  public static func mergeUndoItems<Item: Identifiable>(_ earlier: [Item], _ later: [Item])
    -> [Item]
  {
    let seen = Set(earlier.map(\.id))
    return earlier + later.filter { item in !seen.contains(item.id) }
  }

  /// what the undo pill says about an action on `count` threads and todos.
  public static func undoText(_ kind: UndoKind, count: Int, pinned: Bool) -> String {
    let one = count == 1
    switch kind {
    case .snooze: return one ? "Snoozed" : "\(count) snoozed"
    case .pin:
      if pinned {
        return one ? "Pinned" : "\(count) pinned"
      } else {
        return one ? "Unpinned" : "\(count) unpinned"
      }
    case .delete: return one ? "Deleted" : "\(count) deleted"
    case .move: return one ? "Moved" : "\(count) moved"
    case .spam: return one ? "Marked as spam" : "\(count) marked as spam"
    case .notSpam: return one ? "Moved to Inbox" : "\(count) moved to Inbox"
    case .trash: return one ? "Moved to trash" : "\(count) moved to trash"
    case .label: return one ? "Labels changed" : "Labels changed on \(count)"
    case .read: return one ? "Marked as read" : "\(count) marked as read"
    case .unread: return one ? "Marked as unread" : "\(count) marked as unread"
    case .done: return one ? "Done" : "\(count) done"
    }
  }
}
