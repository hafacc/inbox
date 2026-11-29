// gmail label changes made offline or not yet sent, kept in the order they were made and sent one
// request per thread. Ported from shared/src/offline-queue.ts; runs
// shared/testdata/offline-queue-fixtures.json.

import Foundation

/// a change that replays in order: by `seq`, and changes numbered alike by `id`.
public protocol ReplayOrdered {
  /// unique id, which orders changes numbered alike.
  var id: String { get }
  /// position in the order the user made changes.
  var seq: Int { get }
}

/// a Gmail label change waiting to be sent, in the order the user made it.
public struct LabelChange: Sendable, Hashable, Codable, ReplayOrdered, ThreadLabelChanging {
  /// unique id, its key where the queue is stored: two writers share one store and number their
  /// changes from the same highest `seq`, so `seq` alone can repeat.
  public let id: String
  /// position in the order the user made changes.
  public let seq: Int
  /// gmail thread id.
  public let threadId: String
  /// label ids to add.
  public let add: [String]
  /// label ids to remove.
  public let remove: [String]
  /// whether Done or Snooze was tapped on a notification, which says so if Gmail refuses it for
  /// good.
  public let fromNotification: Bool

  /// a label change.
  public init(
    id: String, seq: Int, threadId: String, add: [String], remove: [String],
    fromNotification: Bool = false
  ) {
    self.id = id
    self.seq = seq
    self.threadId = threadId
    self.add = add
    self.remove = remove
    self.fromNotification = fromNotification
  }

  private enum CodingKeys: String, CodingKey {
    case id, seq, threadId, add, remove, fromNotification
  }

  /// decode a change; one stored without `fromNotification` wasn't made from a notification.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    seq = try container.decode(Int.self, forKey: .seq)
    threadId = try container.decode(String.self, forKey: .threadId)
    add = try container.decode([String].self, forKey: .add)
    remove = try container.decode([String].self, forKey: .remove)
    fromNotification =
      try container.decodeIfPresent(Bool.self, forKey: .fromNotification) ?? false
  }

  /// the same change with other label ids.
  public func withLabels(add: [String], remove: [String]) -> LabelChange {
    LabelChange(
      id: id, seq: seq, threadId: threadId, add: add, remove: remove,
      fromNotification: fromNotification)
  }
}

/// a change as the user made it, before the queue numbers it.
public struct NewLabelChange: Sendable, Hashable, Codable {
  /// gmail thread id.
  public let threadId: String
  /// label ids to add.
  public let add: [String]
  /// label ids to remove.
  public let remove: [String]
  /// whether Done or Snooze was tapped on a notification.
  public let fromNotification: Bool

  /// a new label change.
  public init(threadId: String, add: [String], remove: [String], fromNotification: Bool = false) {
    self.threadId = threadId
    self.add = add
    self.remove = remove
    self.fromNotification = fromNotification
  }

  private enum CodingKeys: String, CodingKey {
    case threadId, add, remove, fromNotification
  }

  /// decode a change; one without `fromNotification` wasn't made from a notification.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    threadId = try container.decode(String.self, forKey: .threadId)
    add = try container.decode([String].self, forKey: .add)
    remove = try container.decode([String].self, forKey: .remove)
    fromNotification =
      try container.decodeIfPresent(Bool.self, forKey: .fromNotification) ?? false
  }
}

/// how sending one change went: settled and off the queue, or it has to wait.
public enum ReplayAnswer: Sendable, Hashable {
  /// sent, and taken off the queue.
  case settled
  /// has to wait; start no more.
  case later
}

/// the offline label-change queue.
public enum OfflineQueue {
  /// a new random change id.
  public static func randomId() -> String {
    UUID().uuidString.lowercased()
  }

  /// append a change, numbered after every change already queued.
  public static func enqueue(
    _ queue: [LabelChange], _ change: NewLabelChange, newId: () -> String = randomId
  ) -> [LabelChange] {
    enqueueAll(queue, [change], newId: newId)
  }

  /// append several changes in order, numbered after every change already queued, each with a
  /// new id.
  public static func enqueueAll(
    _ queue: [LabelChange], _ changes: [NewLabelChange], newId: () -> String = randomId
  ) -> [LabelChange] {
    let highest = queue.reduce(0) { seq, entry in max(seq, entry.seq) }
    return queue
      + changes.enumerated().map { index, change in
        LabelChange(
          id: newId(), seq: highest + index + 1, threadId: change.threadId, add: change.add,
          remove: change.remove, fromNotification: change.fromNotification)
      }
  }

  /// the queue in the order to replay it; changes numbered alike go by id.
  public static func inReplayOrder<Change: ReplayOrdered>(_ queue: [Change]) -> [Change] {
    queue.sorted { left, right in
      if left.seq != right.seq {
        left.seq < right.seq
      } else {
        JavaScriptText.precedes(left.id, right.id)
      }
    }
  }

  /// labels after a change; a label both added and removed ends up added.
  public static func applyChange(_ labelIds: [String], add: [String], remove: [String])
    -> [String]
  {
    var out = Set(labelIds)
    out.subtract(remove)
    out.formUnion(add)
    return out.sorted(by: JavaScriptText.precedes)
  }

  /// merge each thread's queued changes into one net change, so replay sends one request per
  /// thread.
  ///
  /// Each merged change takes the place (and the id) of that thread's last change.
  public static func compact(_ queue: [LabelChange]) -> [LabelChange] {
    var threadOrder: [String] = []
    var byThread: [String: (id: String, seq: Int, add: Set<String>, remove: Set<String>)] = [:]
    for change in inReplayOrder(queue) {
      var net = byThread[change.threadId] ?? (change.id, change.seq, [], [])
      if byThread[change.threadId] == nil { threadOrder.append(change.threadId) }
      for label in change.remove {
        net.add.remove(label)
        net.remove.insert(label)
      }
      for label in change.add {
        net.remove.remove(label)
        net.add.insert(label)
      }
      net.id = change.id
      net.seq = change.seq
      byThread[change.threadId] = net
    }
    let merged = threadOrder.compactMap { threadId in
      byThread[threadId].map { net in
        LabelChange(
          id: net.id, seq: net.seq, threadId: threadId,
          add: net.add.sorted(by: JavaScriptText.precedes),
          remove: net.remove.sorted(by: JavaScriptText.precedes))
      }
    }
    return inReplayOrder(merged)
  }

  /// send the queue in replay order (compacted) until it is empty or a change has to wait, also
  /// sending changes queued while it runs.
  ///
  /// Up to `limit` are sent at once, since compacting leaves one change per thread and threads
  /// don't interact. `send` settles one change and takes it off the queue, or answers `.later` to
  /// stop starting more; returns whether the queue emptied.
  public static func replay(
    queue: @Sendable () async -> [LabelChange],
    send: @escaping @Sendable (LabelChange) async -> ReplayAnswer,
    limit: Int = 1
  ) async -> Bool {
    while true {
      let pending = compact(await queue())
      if pending.isEmpty { return true }
      let cursor = ReplayCursor(pending)
      await withTaskGroup(of: Void.self) { group in
        for _ in 0..<min(limit, pending.count) {
          group.addTask {
            while let change = await cursor.take() {
              if await send(change) == .later { await cursor.wait() }
            }
          }
        }
      }
      if await cursor.waiting { return false }
    }
  }
}

// the changes one replay round hands its workers, and whether one has to wait.
private actor ReplayCursor {
  private let pending: [LabelChange]
  private var next = 0
  private(set) var waiting = false

  init(_ pending: [LabelChange]) {
    self.pending = pending
  }

  func take() -> LabelChange? {
    if !waiting, next < pending.count {
      next += 1
      return pending[next - 1]
    } else {
      return nil
    }
  }

  func wait() {
    waiting = true
  }
}
