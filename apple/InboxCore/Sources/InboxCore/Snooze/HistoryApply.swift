import Foundation

/// a message as a history record carries it.
public struct HistoryMessage: Sendable, Hashable, Codable {
  /// gmail message id.
  public let id: String
  /// its thread.
  public let threadId: String
  /// its labels, on an added message.
  public let labelIds: [String]?

  /// make a message from its ids and labels.
  public init(id: String, threadId: String, labelIds: [String]? = nil) {
    self.id = id
    self.threadId = threadId
    self.labelIds = labelIds
  }
}

/// a message a history record adds or deletes.
public struct HistoryMessageChange: Sendable, Hashable, Codable {
  /// the message.
  public let message: HistoryMessage

  /// make a change from its message.
  public init(message: HistoryMessage) {
    self.message = message
  }
}

/// labels a history record adds to or removes from a message.
public struct HistoryLabelChange: Sendable, Hashable, Codable {
  /// the message.
  public let message: HistoryMessage
  /// the labels added or removed.
  public let labelIds: [String]?

  /// make a change from its message and labels.
  public init(message: HistoryMessage, labelIds: [String]?) {
    self.message = message
    self.labelIds = labelIds
  }
}

/// one `history.list` record, reduced to what the saved copy needs.
public struct HistoryRecord: Sendable, Hashable, Codable {
  /// messages added.
  public let messagesAdded: [HistoryMessageChange]?
  /// messages deleted for good.
  public let messagesDeleted: [HistoryMessageChange]?
  /// labels added to messages.
  public let labelsAdded: [HistoryLabelChange]?
  /// labels removed from messages.
  public let labelsRemoved: [HistoryLabelChange]?

  /// make a record from its changes.
  public init(
    messagesAdded: [HistoryMessageChange]? = nil, messagesDeleted: [HistoryMessageChange]? = nil,
    labelsAdded: [HistoryLabelChange]? = nil, labelsRemoved: [HistoryLabelChange]? = nil
  ) {
    self.messagesAdded = messagesAdded
    self.messagesDeleted = messagesDeleted
    self.labelsAdded = labelsAdded
    self.labelsRemoved = labelsRemoved
  }
}

/// one message of a saved thread and its labels (an entry of TS `SavedMessages`).
public struct SavedThreadMessage: Sendable, Hashable, Codable {
  /// gmail message id.
  public let id: String
  /// its label ids.
  public let labelIds: [String]

  /// make a saved message from its id and labels.
  public init(id: String, labelIds: [String]) {
    self.id = id
    self.labelIds = labelIds
  }
}

/// what history means for the saved copy.
public struct HistoryChanges: Sendable, Hashable {
  /// saved threads whose labels or messages changed, with every message's labels after (new ones
  /// too), in thread order.
  public let relabeled: [String: [SavedThreadMessage]]
  /// saved threads' new messages to read one by one and add to their saved bodies, in the order
  /// history added them.
  public let added: [String: [String]]
  /// saved threads whose every message was deleted.
  public let removed: [String]
  /// threads to read whole: new mail on a newly kept thread, one entering the inbox, or a label
  /// change on a saved thread's message the copy doesn't know.
  public let fetch: [String]
  /// other threads history named, whose list rows may be out of date.
  public let touched: [String]
  /// threads among `touched` with new mail (or out of spam or trash) that no other reason keeps:
  /// read only far enough to tell whether they are encrypted, and read whole when they are.
  public let check: [String]
}

/// how a device brings its saved copy up to date from Gmail's history
/// (`shared/src/history-apply.ts`).
public enum HistoryApply {
  private static let entering = "INBOX"
  // labels that bring a thread into the saved set at any age.
  private static let kept: Set<String> = [entering, "DRAFT"]
  private static let hidden: Set<String> = ["SPAM", "TRASH"]

  private struct OrderedMessages {
    var ids: [String]
    var labels: [String: [String]]

    init(_ messages: [SavedThreadMessage]) {
      ids = []
      labels = [:]
      for message in messages {
        set(message.id, message.labelIds)
      }
    }

    mutating func set(_ id: String, _ labelIds: [String]) {
      if labels[id] == nil { ids.append(id) }
      labels[id] = labelIds
    }

    mutating func delete(_ id: String) -> Bool {
      if labels.removeValue(forKey: id) != nil {
        ids.removeAll { known in known == id }
        return true
      } else {
        return false
      }
    }

    var messages: [SavedThreadMessage] {
      ids.map { id in SavedThreadMessage(id: id, labelIds: labels[id] ?? []) }
    }
  }

  /// apply history `records`, oldest first, to the saved threads `saved` returns (nil for one not
  /// saved).
  ///
  /// With `days` 0 only the inbox, drafts and snoozed threads are kept, so new mail elsewhere isn't
  /// read. Each id is in at most one of the lists, in the order history first named it.
  public static func applyHistory(
    _ records: [HistoryRecord], saved: (String) -> [SavedThreadMessage]?, days: Int
  ) -> HistoryChanges {
    var working: [String: OrderedMessages] = [:]
    var added: [String: [String]] = [:]
    var changed: Set<String> = []
    var fetch: Set<String> = []
    var touched: Set<String> = []
    var check: Set<String> = []
    var order: [String] = []
    var seen: Set<String> = []

    func note(_ threadId: String) {
      if seen.insert(threadId).inserted { order.append(threadId) }
    }
    func load(_ threadId: String) -> Bool {
      if working[threadId] != nil {
        return true
      } else if let stored = saved(threadId) {
        working[threadId] = OrderedMessages(stored)
        return true
      } else {
        return false
      }
    }
    func read(_ threadId: String) {
      fetch.insert(threadId)
      added[threadId] = nil
      touched.remove(threadId)
      check.remove(threadId)
    }
    func touch(_ threadId: String) {
      if !fetch.contains(threadId) { touched.insert(threadId) }
    }
    func relabel(_ message: HistoryMessage, _ labelIds: [String], adding: Bool) {
      let threadId = message.threadId
      note(threadId)
      if fetch.contains(threadId) { return }
      guard load(threadId) else {
        let isEntering =
          adding
          ? labelIds.contains(where: kept.contains)
          : days > 0 && labelIds.contains(where: hidden.contains)
        if isEntering { read(threadId) } else { touch(threadId) }
        if !isEntering && !adding && labelIds.contains(where: hidden.contains) {
          check.insert(threadId)
        }
        return
      }
      guard let labels = working[threadId]?.labels[message.id] else {
        read(threadId)
        return
      }
      let next =
        adding
        ? labels + labelIds.filter { label in !labels.contains(label) }
        : labels.filter { label in !labelIds.contains(label) }
      if next.count != labels.count {
        working[threadId]?.set(message.id, next)
        changed.insert(threadId)
      }
    }

    for record in records {
      for change in record.messagesAdded ?? [] {
        let message = change.message
        let threadId = message.threadId
        note(threadId)
        if fetch.contains(threadId) { continue }
        let labels = message.labelIds ?? []
        if load(threadId) {
          if working[threadId]?.labels[message.id] == nil {
            working[threadId]?.set(message.id, labels)
            added[threadId, default: []].append(message.id)
            changed.insert(threadId)
          }
          continue
        }
        let keeps =
          labels.contains(where: kept.contains)
          || (days > 0 && !labels.contains(where: hidden.contains))
        if keeps {
          read(threadId)
        } else {
          touch(threadId)
          if !labels.contains(where: hidden.contains) { check.insert(threadId) }
        }
      }
      for change in record.labelsAdded ?? [] {
        relabel(change.message, change.labelIds ?? [], adding: true)
      }
      for change in record.labelsRemoved ?? [] {
        relabel(change.message, change.labelIds ?? [], adding: false)
      }
      for change in record.messagesDeleted ?? [] {
        let message = change.message
        let threadId = message.threadId
        note(threadId)
        if fetch.contains(threadId) { continue }
        if !load(threadId) {
          touch(threadId)
        } else if working[threadId]?.delete(message.id) == true {
          changed.insert(threadId)
          let fresh = added[threadId]?.filter { id in id != message.id }
          if let fresh, !fresh.isEmpty { added[threadId] = fresh } else { added[threadId] = nil }
        }
      }
    }

    var relabeled: [String: [SavedThreadMessage]] = [:]
    var addedOut: [String: [String]] = [:]
    var removed: [String] = []
    for threadId in order where !fetch.contains(threadId) && changed.contains(threadId) {
      guard let messages = working[threadId] else { continue }
      if messages.ids.isEmpty {
        removed.append(threadId)
      } else {
        relabeled[threadId] = messages.messages
        if let fresh = added[threadId] { addedOut[threadId] = fresh }
      }
    }
    return HistoryChanges(
      relabeled: relabeled, added: addedOut, removed: removed,
      fetch: order.filter(fetch.contains), touched: order.filter(touched.contains),
      check: order.filter { threadId in check.contains(threadId) && touched.contains(threadId) })
  }

  /// the order to read `fetch` (threads to read whole, from `applyHistory`): those history put in
  /// the inbox (new mail carrying INBOX, or INBOX added) first, then the rest, each most recently
  /// named first, so the inbox's newest mail is saved before older and other mail.
  public static func readOrder(_ records: [HistoryRecord], _ fetch: [String]) -> [String] {
    var inbox: Set<String> = []
    var lastNamed: [String: Int] = [:]
    for (position, record) in records.enumerated() {
      for change in record.messagesAdded ?? [] {
        lastNamed[change.message.threadId] = position
        if change.message.labelIds?.contains(entering) == true {
          inbox.insert(change.message.threadId)
        }
      }
      for change in record.labelsAdded ?? [] {
        lastNamed[change.message.threadId] = position
        if change.labelIds?.contains(entering) == true { inbox.insert(change.message.threadId) }
      }
      for change in record.labelsRemoved ?? [] {
        lastNamed[change.message.threadId] = position
      }
      for change in record.messagesDeleted ?? [] {
        lastNamed[change.message.threadId] = position
      }
    }
    func rank(_ threadId: String) -> Int { inbox.contains(threadId) ? 0 : 1 }
    return fetch.enumerated()
      .sorted { left, right in
        let leftKey = (rank(left.element), -(lastNamed[left.element] ?? -1), left.offset)
        let rightKey = (rank(right.element), -(lastNamed[right.element] ?? -1), right.offset)
        return leftKey < rightKey
      }
      .map(\.element)
  }

  /// a thread's labels: every label on any of its messages, in first-seen order.
  public static func threadLabels(_ messages: [SavedThreadMessage]) -> [String] {
    var seen: Set<String> = []
    var labels: [String] = []
    for message in messages {
      for label in message.labelIds where seen.insert(label).inserted {
        labels.append(label)
      }
    }
    return labels
  }
}
