// laying label changes still queued for Gmail over a row Gmail just sent, so a fresh copy doesn't
// undo them on screen. Ported from shared/src/queued-rows.ts; runs
// shared/testdata/queued-row-fixtures.json.

/// what a queued change touches of a row.
public protocol QueuedRow {
  /// gmail thread id.
  var id: String { get }
  /// its labels, sorted.
  var labelIds: [String] { get set }
  /// whether any of its messages is unread.
  var unread: Bool { get set }
}

/// queued label changes laid over rows.
public enum QueuedRows {
  private static let unreadLabel = "UNREAD"

  /// a row's labels after a change: its removals, then its additions, sorted.
  public static func labelsAfter(_ labelIds: [String], change: LabelChange) -> [String] {
    OfflineQueue.applyChange(labelIds, add: change.add, remove: change.remove)
  }

  /// a row's unread flag after a change: only a change to `UNREAD` itself moves it, and adding
  /// wins.
  public static func unreadAfter(_ unread: Bool, change: LabelChange) -> Bool {
    if change.add.contains(unreadLabel) {
      return true
    } else if change.remove.contains(unreadLabel) {
      return false
    } else {
      return unread
    }
  }

  /// `row` with every change in `queue` for its thread applied in replay order, whatever order
  /// `queue` holds them in; `row` itself when none moves it.
  public static func withQueued<Row: QueuedRow>(_ row: Row, queue: [LabelChange]) -> Row {
    var labelIds = row.labelIds
    var unread = row.unread
    for change in OfflineQueue.inReplayOrder(queue) where change.threadId == row.id {
      labelIds = labelsAfter(labelIds, change: change)
      unread = unreadAfter(unread, change: change)
    }
    if unread == row.unread && labelIds == row.labelIds {
      return row
    } else {
      var moved = row
      moved.labelIds = labelIds
      moved.unread = unread
      return moved
    }
  }
}
