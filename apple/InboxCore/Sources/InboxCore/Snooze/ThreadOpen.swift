import Foundation

/// a message of an opened thread as the opening rule sees it.
public struct OpeningMessage: Sendable, Hashable, Codable {
  /// message id.
  public let id: String
  /// whether it is unread.
  public let unread: Bool

  /// make a message from its id and whether it is unread.
  public init(id: String, unread: Bool) {
    self.id = id
    self.unread = unread
  }
}

/// how a thread first shows when it opens.
public struct ThreadOpenState: Sendable, Hashable, Codable {
  /// ids of the messages that start expanded, in thread order.
  public let expanded: [String]
  /// id of the message the view scrolls to, or nil for an empty thread.
  public let scrollTo: String?
}

/// how a thread opens (`shared/src/thread-open.ts`).
public enum ThreadOpen {
  /// how a thread opens: which messages start expanded and where the view scrolls.
  ///
  /// Every unread message and the last message start expanded. The view scrolls to the first
  /// unread message, or to the last message when none is unread. `messages` are oldest first.
  public static func threadOpenState(_ messages: [OpeningMessage]) -> ThreadOpenState {
    let lastIndex = messages.indices.last
    let expanded = messages.enumerated()
      .filter { index, message in message.unread || index == lastIndex }
      .map { _, message in message.id }
    let firstUnread = messages.first { message in message.unread }
    return ThreadOpenState(expanded: expanded, scrollTo: (firstUnread ?? messages.last)?.id)
  }

  /// the fewest read messages in a row that fold into one "N older messages" row.
  public static let olderRunMin = 3

  /// how many of a thread's last messages always show as their own rows.
  public static let olderKeptLast = 3

  /// the runs of message ids that fold into one "N older messages" row when a thread opens.
  ///
  /// The first message, the last ``olderKeptLast``, every unread one, and every one
  /// ``threadOpenState(_:)`` expands or scrolls to keep their own rows. The rest form runs between
  /// them, and a run folds only when it holds at least ``olderRunMin`` messages. `messages` are
  /// oldest first, as the thread opens; the folds hold while it stays open.
  public static func olderRuns(_ messages: [OpeningMessage]) -> [[String]] {
    let opening = threadOpenState(messages)
    var kept = Set(opening.expanded)
    if let scrollTo = opening.scrollTo {
      kept.insert(scrollTo)
    }
    var runs: [[String]] = []
    var run: [String] = []
    for (index, message) in messages.enumerated() {
      let keep =
        index == 0 || index >= messages.count - olderKeptLast || message.unread
        || kept.contains(message.id)
      if keep {
        if run.count >= olderRunMin {
          runs.append(run)
        }
        run = []
      } else {
        run.append(message.id)
      }
    }
    if run.count >= olderRunMin {
      runs.append(run)
    }
    return runs
  }

  /// an open thread's items with each of `runs` folded into one row where its first message was.
  ///
  /// `messageId` gives an item's message id, or nil for a draft or scheduled line, which always
  /// shows. A run folds only while at least ``olderRunMin`` of its messages are still among the
  /// items; else they show as their own rows.
  public static func foldOlder<Item>(
    _ items: [Item], messageId: (Item) -> String?, runs: [[String]]
  ) -> [ThreadRow<Item>] {
    let present = Set(items.compactMap(messageId))
    var runOf: [String: [String]] = [:]
    for run in runs {
      let ids = run.filter { id in present.contains(id) }
      if ids.count >= olderRunMin {
        for id in ids {
          runOf[id] = ids
        }
      }
    }
    return items.flatMap { item -> [ThreadRow<Item>] in
      if let id = messageId(item), let ids = runOf[id] {
        return ids.first == id ? [.older(ids)] : []
      } else {
        return [.item(item)]
      }
    }
  }
}

/// a row of an open thread's card: one of its items, or a run of messages folded into one row.
public enum ThreadRow<Item> {
  /// one item shown as itself.
  case item(Item)
  /// the ids of a run of messages folded into one "N older messages" row.
  case older([String])
}

extension ThreadRow: Sendable where Item: Sendable {}
extension ThreadRow: Equatable where Item: Equatable {}
