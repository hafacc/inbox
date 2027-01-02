import Foundation

/// a label's colors as Gmail takes them.
public struct LabelColorInput: Sendable, Hashable, Codable {
  /// text color, `#rrggbb`.
  public let textColor: String
  /// background color, `#rrggbb`.
  public let backgroundColor: String

  /// make colors.
  public init(textColor: String, backgroundColor: String) {
    self.textColor = textColor
    self.backgroundColor = backgroundColor
  }
}

/// a label's colors as Gmail lists them, either possibly absent.
public struct QueueLabelColor: Sendable, Hashable, Codable {
  /// text color, `#rrggbb`.
  public let textColor: String?
  /// background color, `#rrggbb`.
  public let backgroundColor: String?

  /// make colors.
  public init(textColor: String?, backgroundColor: String?) {
    self.textColor = textColor
    self.backgroundColor = backgroundColor
  }
}

/// whether a label is Gmail's own or the user's.
public enum QueueLabelType: String, Sendable, Hashable, Codable {
  /// gmail's own.
  case system
  /// the user's.
  case user
}

/// whether Gmail's label list shows a label.
public enum LabelListVisibility: String, Sendable, Hashable, Codable {
  /// shown.
  case labelShow
  /// shown when it has unread mail.
  case labelShowIfUnread
  /// hidden.
  case labelHide
}

/// a Gmail label as the queue shows it.
public struct QueueLabel: Sendable, Hashable, Codable {
  /// label id.
  public let id: String
  /// full name; `/` separates nesting.
  public let name: String
  /// gmail's own or the user's.
  public let type: QueueLabelType
  /// whether the label list shows it.
  public let labelListVisibility: LabelListVisibility?
  /// its colors.
  public let color: QueueLabelColor?
  /// threads with the label.
  public let threadsTotal: Int?
  /// unread threads with the label.
  public let threadsUnread: Int?

  /// make a label.
  public init(
    id: String, name: String, type: QueueLabelType,
    labelListVisibility: LabelListVisibility? = nil, color: QueueLabelColor? = nil,
    threadsTotal: Int? = nil, threadsUnread: Int? = nil
  ) {
    self.id = id
    self.name = name
    self.type = type
    self.labelListVisibility = labelListVisibility
    self.color = color
    self.threadsTotal = threadsTotal
    self.threadsUnread = threadsUnread
  }
}

/// a thread's label change waiting to be sent, as the account queue reads it.
public protocol ThreadLabelChanging: Sendable {
  /// position in the order the user made changes.
  var seq: Int { get }
  /// gmail thread id.
  var threadId: String { get }
  /// label ids to add.
  var add: [String] { get }
  /// label ids to remove.
  var remove: [String] { get }
  /// the same change with other label ids.
  func withLabels(add: [String], remove: [String]) -> Self
}

/// a thread's label change waiting to be sent.
public struct ThreadLabelChange: ThreadLabelChanging, Hashable, Codable {
  /// position in the order the user made changes.
  public let seq: Int
  /// gmail thread id.
  public let threadId: String
  /// label ids to add.
  public let add: [String]
  /// label ids to remove.
  public let remove: [String]

  /// make a change.
  public init(seq: Int, threadId: String, add: [String], remove: [String]) {
    self.seq = seq
    self.threadId = threadId
    self.add = add
    self.remove = remove
  }

  /// the same change with other label ids.
  public func withLabels(add: [String], remove: [String]) -> ThreadLabelChange {
    ThreadLabelChange(seq: seq, threadId: threadId, add: add, remove: remove)
  }
}

/// an account change before it is numbered (TypeScript's `NewAccountChange`).
public enum AccountChangeBody: Sendable, Hashable, Codable {
  /// make a user label, under a local id until Gmail makes it.
  case createLabel(labelId: String, name: String, color: LabelColorInput?)
  /// rename a label or change its colors; nil keeps either.
  case patchLabel(labelId: String, name: String?, color: LabelColorInput?)
  /// make a filter under a local id, in place of `replacing` (deleted once this one is made).
  case createFilter(
    filterId: String, criteria: GmailFilterCriteria, action: GmailFilterAction, replacing: String?)
  /// delete a filter.
  case deleteFilter(filterId: String)
  /// label the threads a search finds now (a new filter applied to mail already there).
  case labelMatching(query: String, add: [String], remove: [String])

  private enum CodingKeys: String, CodingKey {
    case kind, labelId, name, color, filterId, criteria, action, replacing, query, add, remove
  }

  /// decode a change from its `kind`-tagged JSON.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(String.self, forKey: .kind)
    switch kind {
    case "createLabel":
      self = .createLabel(
        labelId: try container.decode(String.self, forKey: .labelId),
        name: try container.decode(String.self, forKey: .name),
        color: try container.decodeIfPresent(LabelColorInput.self, forKey: .color))
    case "patchLabel":
      self = .patchLabel(
        labelId: try container.decode(String.self, forKey: .labelId),
        name: try container.decodeIfPresent(String.self, forKey: .name),
        color: try container.decodeIfPresent(LabelColorInput.self, forKey: .color))
    case "createFilter":
      self = .createFilter(
        filterId: try container.decode(String.self, forKey: .filterId),
        criteria: try container.decode(GmailFilterCriteria.self, forKey: .criteria),
        action: try container.decode(GmailFilterAction.self, forKey: .action),
        replacing: try container.decodeIfPresent(String.self, forKey: .replacing))
    case "deleteFilter":
      self = .deleteFilter(filterId: try container.decode(String.self, forKey: .filterId))
    case "labelMatching":
      self = .labelMatching(
        query: try container.decode(String.self, forKey: .query),
        add: try container.decode([String].self, forKey: .add),
        remove: try container.decode([String].self, forKey: .remove))
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: container, debugDescription: "Unknown account change \(kind)")
    }
  }

  /// encode a change as `kind`-tagged JSON.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .createLabel(let labelId, let name, let color):
      try container.encode("createLabel", forKey: .kind)
      try container.encode(labelId, forKey: .labelId)
      try container.encode(name, forKey: .name)
      try container.encodeIfPresent(color, forKey: .color)
    case .patchLabel(let labelId, let name, let color):
      try container.encode("patchLabel", forKey: .kind)
      try container.encode(labelId, forKey: .labelId)
      try container.encodeIfPresent(name, forKey: .name)
      try container.encodeIfPresent(color, forKey: .color)
    case .createFilter(let filterId, let criteria, let action, let replacing):
      try container.encode("createFilter", forKey: .kind)
      try container.encode(filterId, forKey: .filterId)
      try container.encode(criteria, forKey: .criteria)
      try container.encode(action, forKey: .action)
      try container.encodeIfPresent(replacing, forKey: .replacing)
    case .deleteFilter(let filterId):
      try container.encode("deleteFilter", forKey: .kind)
      try container.encode(filterId, forKey: .filterId)
    case .labelMatching(let query, let add, let remove):
      try container.encode("labelMatching", forKey: .kind)
      try container.encode(query, forKey: .query)
      try container.encode(add, forKey: .add)
      try container.encode(remove, forKey: .remove)
    }
  }
}

/// a change to the account's labels or filters waiting to be sent, in the order the user made it.
///
/// A label or filter made on the device has a local id until Gmail makes it; later changes name it
/// by that id and are rewritten to Gmail's once it comes back.
public struct AccountChange: Sendable, Hashable, Codable {
  /// position in the order the user made changes.
  public let seq: Int
  /// what the change does.
  public let body: AccountChangeBody

  /// make a numbered change.
  public init(seq: Int, body: AccountChangeBody) {
    self.seq = seq
    self.body = body
  }

  private enum CodingKeys: String, CodingKey {
    case seq
  }

  /// decode a change from its flat JSON: `seq` beside the body's fields.
  public init(from decoder: Decoder) throws {
    seq = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .seq)
    body = try AccountChangeBody(from: decoder)
  }

  /// encode a change as flat JSON: `seq` beside the body's fields.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(seq, forKey: .seq)
    try body.encode(to: encoder)
  }
}

/// the queue of label and filter changes waiting for Gmail (`shared/src/account-queue.ts`).
public enum AccountQueue {
  /// start of an id made on the device for a label or filter Gmail hasn't made yet.
  public static let localIdPrefix = "local:"

  /// whether an id stands in for one Gmail hasn't given yet.
  public static func isLocalId(_ id: String) -> Bool {
    JavaScriptText.startsWith(id, localIdPrefix)
  }

  /// a new id to stand in for a label or filter until Gmail makes it.
  public static func newLocalId() -> String {
    "\(localIdPrefix)\(UUID().uuidString.lowercased())"
  }

  /// append a change, numbered after every change already queued.
  public static func enqueueAccount(_ queue: [AccountChange], _ change: AccountChangeBody)
    -> [AccountChange]
  {
    let highest = queue.reduce(0) { seq, entry in max(seq, entry.seq) }
    return queue + [AccountChange(seq: highest + 1, body: change)]
  }

  /// the stored queue, then the changes made before it was read, numbered after it.
  public static func joinAccountQueues(stored: [AccountChange], early: [AccountChange])
    -> [AccountChange]
  {
    SearchText.stableSorted(early) { left, right in left.seq < right.seq }
      .reduce(stored) { queue, change in enqueueAccount(queue, change.body) }
  }

  /// the change to send next: the earliest made.
  public static func nextAccountChange(_ queue: [AccountChange]) -> AccountChange? {
    queue.reduce(nil) { (first: AccountChange?, entry) in
      first.map { first in entry.seq < first.seq ? entry : first } ?? entry
    }
  }

  private static func swapId(_ ids: [String], from: String, to: String) -> [String] {
    ids.map { id in id == from ? to : id }
  }

  private static func usesLabel(_ action: GmailFilterAction, _ labelId: String) -> Bool {
    (action.addLabelIds?.contains(labelId) ?? false)
      || (action.removeLabelIds?.contains(labelId) ?? false)
  }

  private static func resolveOne(_ change: AccountChange, localId: String, gmailId: String)
    -> AccountChange
  {
    switch change.body {
    case .patchLabel(let labelId, let name, let color) where labelId == localId:
      return AccountChange(
        seq: change.seq, body: .patchLabel(labelId: gmailId, name: name, color: color))
    case .deleteFilter(let filterId) where filterId == localId:
      return AccountChange(seq: change.seq, body: .deleteFilter(filterId: gmailId))
    case .createFilter(let filterId, let criteria, let action, let replacing)
    where replacing == localId || usesLabel(action, localId):
      let swapped = GmailFilterAction(
        addLabelIds: action.addLabelIds.map { ids in swapId(ids, from: localId, to: gmailId) },
        removeLabelIds: action.removeLabelIds.map { ids in swapId(ids, from: localId, to: gmailId)
        },
        forward: action.forward)
      return AccountChange(
        seq: change.seq,
        body: .createFilter(
          filterId: filterId, criteria: criteria, action: swapped,
          replacing: replacing == localId ? gmailId : replacing))
    case .labelMatching(let query, let add, let remove)
    where add.contains(localId) || remove.contains(localId):
      return AccountChange(
        seq: change.seq,
        body: .labelMatching(
          query: query, add: swapId(add, from: localId, to: gmailId),
          remove: swapId(remove, from: localId, to: gmailId)))
    default:
      return change
    }
  }

  /// name Gmail's id wherever later changes name a label or filter by its local id.
  public static func resolveLocalId(_ queue: [AccountChange], localId: String, gmailId: String)
    -> [AccountChange]
  {
    queue.map { change in resolveOne(change, localId: localId, gmailId: gmailId) }
  }

  private static func withoutOne(_ change: AccountChange, localId: String) -> [AccountChange] {
    switch change.body {
    case .patchLabel(let labelId, _, _) where labelId == localId:
      return []
    case .deleteFilter(let filterId) where filterId == localId:
      return []
    case .createFilter(_, _, let action, _) where usesLabel(action, localId):
      return []
    case .labelMatching(_, let add, let remove)
    where add.contains(localId) || remove.contains(localId):
      return []
    case .createFilter(let filterId, let criteria, let action, let replacing)
    where replacing == localId:
      return [
        AccountChange(
          seq: change.seq,
          body: .createFilter(
            filterId: filterId, criteria: criteria, action: action, replacing: nil))
      ]
    default:
      return [change]
    }
  }

  /// forget a label or filter Gmail refused to make: changes to it go, and so do a filter or a
  /// labeling of matching mail that would use the label; a filter that was to replace it replaces
  /// nothing.
  public static func withoutLocalId(_ queue: [AccountChange], localId: String) -> [AccountChange] {
    queue.flatMap { change in withoutOne(change, localId: localId) }
  }

  /// the queue once the change numbered `seq` reached Gmail.
  public static func changeSent(_ queue: [AccountChange], seq: Int) -> [AccountChange] {
    queue.filter { entry in entry.seq != seq }
  }

  /// the queue once Gmail made the label the change numbered `seq` made, as `gmailId`.
  public static func labelMade(_ queue: [AccountChange], seq: Int, gmailId: String)
    -> [AccountChange]
  {
    guard
      case .createLabel(let labelId, _, _) = queue.first(where: { entry in entry.seq == seq })?
        .body
    else { return queue }
    return resolveLocalId(changeSent(queue, seq: seq), localId: labelId, gmailId: gmailId)
  }

  /// the queue once Gmail made the filter the change numbered `seq` made, as `gmailId`.
  ///
  /// An edit's old filter is deleted next, in that change's place, so a retry doesn't make the
  /// new one twice; Gmail naming the old filter itself (an edit that changed nothing) leaves
  /// nothing to delete.
  public static func filterMade(_ queue: [AccountChange], seq: Int, gmailId: String)
    -> [AccountChange]
  {
    guard
      case .createFilter(let filterId, _, _, let replacing) = queue.first(where: { entry in
        entry.seq == seq
      })?.body
    else { return queue }
    let next: [AccountChange]
    if let replacing, replacing != gmailId {
      next = queue.map { entry in
        entry.seq == seq
          ? AccountChange(seq: seq, body: .deleteFilter(filterId: replacing)) : entry
      }
    } else {
      next = changeSent(queue, seq: seq)
    }
    return resolveLocalId(next, localId: filterId, gmailId: gmailId)
  }

  /// the queue once Gmail refused the change numbered `seq` for good: it goes, with what depended
  /// on it.
  public static func changeRefused(_ queue: [AccountChange], seq: Int) -> [AccountChange] {
    let rest = changeSent(queue, seq: seq)
    switch queue.first(where: { entry in entry.seq == seq })?.body {
    case .createLabel(let labelId, _, _): return withoutLocalId(rest, localId: labelId)
    case .createFilter(let filterId, _, _, _): return withoutLocalId(rest, localId: filterId)
    default: return rest
    }
  }

  /// rename a label in queued thread changes, or drop it with `to` nil; unchanged entries are
  /// returned as they were.
  public static func relabelChanges<Change: ThreadLabelChanging>(
    _ changes: [Change], from: String, to: String?
  ) -> [Change] {
    let swap = { (ids: [String]) in
      if let to {
        ids.map { id in id == from ? to : id }
      } else {
        ids.filter { id in id != from }
      }
    }
    return changes.map { change in
      change.add.contains(from) || change.remove.contains(from)
        ? change.withLabels(add: swap(change.add), remove: swap(change.remove)) : change
    }
  }

  /// thread changes that can go to Gmail now: those of threads none of whose queued changes names
  /// a label Gmail hasn't made yet (a thread's changes go together, in order).
  public static func sendableChanges<Change: ThreadLabelChanging>(_ changes: [Change]) -> [Change] {
    let waiting = Set(
      changes.filter { change in (change.add + change.remove).contains(where: isLocalId) }
        .map { change in change.threadId })
    return changes.filter { change in !waiting.contains(change.threadId) }
  }

  /// gmail's labels as the device shows them: queued new labels added, queued renames and colors
  /// applied.
  public static func labelsWithPending(_ labels: [QueueLabel], queue: [AccountChange])
    -> [QueueLabel]
  {
    var shown = labels
    for change in SearchText.stableSorted(queue, by: { left, right in left.seq < right.seq }) {
      switch change.body {
      case .createLabel(let labelId, let name, let color):
        if shown.contains(where: { label in label.id == labelId }) { continue }
        shown.append(
          QueueLabel(
            id: labelId, name: name, type: .user, labelListVisibility: .labelShow,
            color: color.map(queueColor)))
      case .patchLabel(let labelId, let name, let color):
        shown = shown.map { label in
          label.id == labelId
            ? QueueLabel(
              id: label.id, name: name ?? label.name, type: label.type,
              labelListVisibility: label.labelListVisibility,
              color: color.map(queueColor) ?? label.color, threadsTotal: label.threadsTotal,
              threadsUnread: label.threadsUnread)
            : label
        }
      default:
        continue
      }
    }
    return shown
  }

  private static func queueColor(_ color: LabelColorInput) -> QueueLabelColor {
    QueueLabelColor(textColor: color.textColor, backgroundColor: color.backgroundColor)
  }

  /// gmail's filters as the device shows them: queued new ones added, queued deletes and replaced
  /// ones gone.
  public static func filtersWithPending(_ filters: [GmailFilter], queue: [AccountChange])
    -> [GmailFilter]
  {
    var shown = filters
    for change in SearchText.stableSorted(queue, by: { left, right in left.seq < right.seq }) {
      switch change.body {
      case .createFilter(let filterId, let criteria, let action, let replacing):
        shown = shown.filter { filter in filter.id != replacing && filter.id != filterId }
        shown.append(GmailFilter(id: filterId, criteria: criteria, action: action))
      case .deleteFilter(let filterId):
        shown = shown.filter { filter in filter.id != filterId }
      default:
        continue
      }
    }
    return shown
  }

  /// how many changes haven't reached Gmail: label changes on threads and label or filter edits.
  public static func unsyncedChanges(
    _ queue: [some ThreadLabelChanging], accountQueue: [AccountChange]
  ) -> Int {
    queue.count + accountQueue.count
  }
}
