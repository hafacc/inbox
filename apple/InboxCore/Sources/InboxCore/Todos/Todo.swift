import Foundation

/// whether a todo is done; snoozed is derived, never stored.
public enum TodoState: String, Sendable, Hashable, Codable {
  /// not done (snoozed or not).
  case active = "ACTIVE"
  /// done.
  case done = "DONE"
}

/// the todo lists, in the order the apps offer them.
public enum TodoFilter: String, Sendable, Hashable, Codable, CaseIterable {
  /// not done and not snoozed.
  case active = "ACTIVE"
  /// snoozed until a time still ahead.
  case snoozed = "SNOOZED"
  /// done.
  case done = "DONE"
  /// every live todo.
  case all = "ALL"
}

/// a todo's stored fields, as `users/{uid}/todos/{id}` holds them, without the doc id and the
/// server-set `serverModifiedAt`.
///
/// Encoding writes every field, a missing value as `null`, as the rules expect of a whole doc.
public struct TodoFields: Sendable, Hashable, Codable {
  /// text with latr's inline style markers kept.
  public var text: String
  /// done or not.
  public var state: TodoState
  /// when it was made, epoch milliseconds.
  public var createdAt: Int64
  /// when it was last changed, epoch milliseconds; orders an unmoved row.
  public var modifiedAt: Int64
  /// local `YYYY-MM-DDTHH:mm:ss` it is snoozed until; once past, the time it woke.
  public var snoozeUntil: String?
  /// floats to the top of the active list.
  public var pinned: Bool
  /// where a move put the row; nil orders it by its time.
  public var position: String?
  /// a tombstone: deletes keep the doc so a device's stale copy can't bring it back.
  public var deleted: Bool
  /// how the todo comes back once done; nil for a one-off.
  public var `repeat`: TodoRepeat?
  /// true once marking this one done has made its next copy.
  public var repeatSpawned: Bool
  /// the local `YYYY-MM-DDTHH:mm:ss` this copy of a repeating todo stands for.
  public var occurrence: String?

  /// make fields from their values.
  public init(
    text: String, state: TodoState, createdAt: Int64, modifiedAt: Int64, snoozeUntil: String?,
    pinned: Bool, position: String?, deleted: Bool, repeat: TodoRepeat?, repeatSpawned: Bool,
    occurrence: String?
  ) {
    self.text = text
    self.state = state
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
    self.snoozeUntil = snoozeUntil
    self.pinned = pinned
    self.position = position
    self.deleted = deleted
    self.repeat = `repeat`
    self.repeatSpawned = repeatSpawned
    self.occurrence = occurrence
  }

  private enum CodingKeys: String, CodingKey {
    case text, state, createdAt, modifiedAt, snoozeUntil, pinned, position, deleted
    case `repeat`, repeatSpawned, occurrence
  }

  /// encode every field, nil ones as `null`.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(text, forKey: .text)
    try container.encode(state, forKey: .state)
    try container.encode(createdAt, forKey: .createdAt)
    try container.encode(modifiedAt, forKey: .modifiedAt)
    try container.encode(snoozeUntil, forKey: .snoozeUntil)
    try container.encode(pinned, forKey: .pinned)
    try container.encode(position, forKey: .position)
    try container.encode(deleted, forKey: .deleted)
    try container.encode(`repeat`, forKey: .repeat)
    try container.encode(repeatSpawned, forKey: .repeatSpawned)
    try container.encode(occurrence, forKey: .occurrence)
  }

  /// the fields as Firestore stores them, every one present.
  public var data: [String: JSONValue] {
    let optional = { (value: String?) in value.map(JSONValue.string) ?? .null }
    return [
      "text": .string(text), "state": .string(state.rawValue),
      "createdAt": .number(Double(createdAt)), "modifiedAt": .number(Double(modifiedAt)),
      "snoozeUntil": optional(snoozeUntil), "pinned": .bool(pinned),
      "position": optional(position), "deleted": .bool(deleted),
      "repeat": `repeat`?.data ?? .null, "repeatSpawned": .bool(repeatSpawned),
      "occurrence": optional(occurrence),
    ]
  }
}

/// a todo as the apps hold it: its doc id (`users/{uid}/todos/{id}`) and the fields stored there.
///
/// Encoding writes `id` beside every stored field, a missing value as `null`; ``fields`` is what a
/// Firestore write stores.
public struct Todo: Sendable, Hashable, Codable, TodoTextHolder {
  /// doc id: a UUID for new todos, latr's id for imported ones.
  public var id: String
  /// text with latr's inline style markers kept.
  public var text: String
  /// done or not.
  public var state: TodoState
  /// when it was made, epoch milliseconds.
  public var createdAt: Int64
  /// when it was last changed, epoch milliseconds; orders an unmoved row.
  public var modifiedAt: Int64
  /// local `YYYY-MM-DDTHH:mm:ss` it is snoozed until; once past, the time it woke.
  public var snoozeUntil: String?
  /// floats to the top of the active list.
  public var pinned: Bool
  /// where a move put the row; nil orders it by its time.
  public var position: String?
  /// a tombstone: deletes keep the doc so a device's stale copy can't bring it back.
  public var deleted: Bool
  /// how the todo comes back once done; nil for a one-off.
  public var `repeat`: TodoRepeat?
  /// true once marking this one done has made its next copy.
  public var repeatSpawned: Bool
  /// the local `YYYY-MM-DDTHH:mm:ss` this copy of a repeating todo stands for.
  public var occurrence: String?

  /// make a todo from its id and stored fields.
  public init(id: String, fields: TodoFields) {
    self.id = id
    text = fields.text
    state = fields.state
    createdAt = fields.createdAt
    modifiedAt = fields.modifiedAt
    snoozeUntil = fields.snoozeUntil
    pinned = fields.pinned
    position = fields.position
    deleted = fields.deleted
    self.repeat = fields.repeat
    repeatSpawned = fields.repeatSpawned
    occurrence = fields.occurrence
  }

  /// everything the doc stores: the todo without its id.
  public var fields: TodoFields {
    TodoFields(
      text: text, state: state, createdAt: createdAt, modifiedAt: modifiedAt,
      snoozeUntil: snoozeUntil, pinned: pinned, position: position, deleted: deleted,
      repeat: `repeat`, repeatSpawned: repeatSpawned, occurrence: occurrence)
  }

  private enum CodingKeys: String, CodingKey {
    case id
  }

  /// decode a todo from its stored fields and an `id` beside them.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try container.decode(String.self, forKey: .id), fields: try TodoFields(from: decoder))
  }

  /// encode its stored fields with its `id` beside them.
  public func encode(to encoder: Encoder) throws {
    try fields.encode(to: encoder)
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
  }
}

/// what marking a todo done writes: the done todo, and the next copy when it repeats.
public struct TodoCompletion: Sendable, Hashable {
  /// the todo, marked done.
  public let done: Todo
  /// the repeating todo's next copy, or nil.
  public let spawned: Todo?
}

/// latr's todo rules (`shared/src/todos/todo.ts`): reading, lists, order and edits.
///
/// Local times (`snoozeUntil`, `occurrence`) are read in `timeZone`, the device's own by default.
public enum TodoRules {
  /// a new, empty-handed todo.
  public static func newTodo(id: String, text: String, now: Int64) -> Todo {
    Todo(
      id: id,
      fields: TodoFields(
        text: text, state: .active, createdAt: now, modifiedAt: now, snoozeUntil: nil,
        pinned: false, position: nil, deleted: false, repeat: nil, repeatSpawned: false,
        occurrence: nil))
  }

  /// what a write stores for `todo`; the store adds `serverModifiedAt`.
  public static func todoFields(_ todo: Todo) -> TodoFields {
    todo.fields
  }

  /// a stored state; latr's old `SNOOZED` (and anything else) reads as active.
  public static func readState(_ value: JSONValue?) -> TodoState {
    value?.stringValue == TodoState.done.rawValue ? .done : .active
  }

  private static func readLocalTime(_ value: JSONValue?) -> String? {
    if let text = value?.stringValue, LocalTime.isLocalIso(text) {
      return text
    } else {
      return nil
    }
  }

  private static func readTime(_ value: JSONValue?, or now: Int64) -> Int64 {
    if let number = value?.doubleValue, number.isFinite {
      return Int64(number.rounded(.towardZero))
    } else {
      return now
    }
  }

  /// a stored todo; missing or malformed fields read as latr reads them, missing times as `now`.
  public static func readTodo(id: String, data: [String: JSONValue], now: Int64) -> Todo {
    Todo(
      id: id,
      fields: TodoFields(
        text: data["text"]?.stringValue ?? "",
        state: readState(data["state"]),
        createdAt: readTime(data["createdAt"], or: now),
        modifiedAt: readTime(data["modifiedAt"], or: now),
        snoozeUntil: readLocalTime(data["snoozeUntil"]),
        pinned: data["pinned"]?.boolValue == true,
        position: TodoPosition.readPosition(data["position"]),
        deleted: data["deleted"]?.boolValue == true,
        repeat: TodoRepeatRules.readRepeat(data["repeat"]),
        repeatSpawned: data["repeatSpawned"]?.boolValue == true,
        occurrence: readLocalTime(data["occurrence"])))
  }

  static func epoch(_ iso: String, _ timeZone: TimeZone) -> Int64 {
    LocalTime.toEpoch(iso, timeZone: timeZone) ?? 0
  }

  /// whether a todo is snoozed: not done, its snooze time still ahead.
  ///
  /// Derived, never stored.
  public static func isSnoozed(_ todo: Todo, now: Int64, timeZone: TimeZone = .current) -> Bool {
    if todo.state != .done, let until = todo.snoozeUntil {
      return epoch(until, timeZone) > now
    } else {
      return false
    }
  }

  /// whether `todo` shows in the `filter` list at `now`.
  public static func matchesFilter(
    _ todo: Todo, _ filter: TodoFilter, now: Int64, timeZone: TimeZone = .current
  ) -> Bool {
    switch filter {
    case .all: true
    case .done: todo.state == .done
    case .snoozed: isSnoozed(todo, now: now, timeZone: timeZone)
    case .active: todo.state != .done && !isSnoozed(todo, now: now, timeZone: timeZone)
    }
  }

  /// a row's own place: where a move put it, else its modify time.
  public static func ownKey(_ todo: Todo) -> String {
    todo.position ?? TodoPosition.timeKey(todo.modifiedAt) + TodoPosition.idKey(todo.id)
  }

  /// the time a done todo shows on its row: when it was done, or where a move put it.
  public static func doneTodoDate(_ todo: Todo) -> Int64 {
    TodoPosition.keyTime(ownKey(todo))
  }

  /// the key a todo sorts by among threads in any list, newest first.
  ///
  /// A done one's own place, any other's place in Active (a snoozed or woken one at its wake
  /// time).
  public static func todoListKey(_ todo: Todo, timeZone: TimeZone = .current) -> String {
    if todo.state == .done {
      return ownKey(todo)
    } else {
      return activeKey(todo, timeZone: timeZone)
    }
  }

  /// when a todo sorts among threads in any list: the time ``todoListKey(_:timeZone:)`` starts
  /// with.
  public static func todoListDate(_ todo: Todo, timeZone: TimeZone = .current) -> Int64 {
    TodoPosition.keyTime(todoListKey(todo, timeZone: timeZone))
  }

  /// `todos` in the order they keep among threads, newest first by list key, then id.
  ///
  /// Two with the same time go by the rest of their keys, so a todo started just above another
  /// stays above it.
  public static func newestTodosFirst(_ todos: [Todo], timeZone: TimeZone = .current) -> [Todo] {
    let keyed = todos.map { todo in (todo: todo, key: todoListKey(todo, timeZone: timeZone)) }
    return SearchText.stableSorted(keyed) { left, right in
      if left.key != right.key {
        return JavaScriptText.precedes(right.key, left.key)
      } else {
        return JavaScriptText.precedes(left.todo.id, right.todo.id)
      }
    }
    .map { entry in entry.todo }
  }

  /// a row's place in Active: a row that was snoozed sits at its unsnooze time.
  public static func activeKey(_ todo: Todo, timeZone: TimeZone = .current) -> String {
    if let until = todo.snoozeUntil {
      return TodoPosition.timeKey(epoch(until, timeZone)) + ownKey(todo)
    } else {
      return ownKey(todo)
    }
  }

  /// the key a list orders by, newest first (Snoozed orders by snooze time before it).
  public static func listKey(
    _ todo: Todo, _ filter: TodoFilter, timeZone: TimeZone = .current
  ) -> String {
    filter == .active ? activeKey(todo, timeZone: timeZone) : ownKey(todo)
  }

  /// `todos` in the order the `filter` list shows them.
  ///
  /// Snoozed by snooze time, then every list by ``listKey(_:_:timeZone:)``, newest first, then
  /// id. Pinned rows aren't moved here; the Active list puts them in their own group.
  public static func sortForFilter(
    _ todos: [Todo], _ filter: TodoFilter, timeZone: TimeZone = .current
  ) -> [Todo] {
    let keyed = todos.map { todo in
      let snoozeAt: Int64 =
        if filter == .snoozed, let until = todo.snoozeUntil { epoch(until, timeZone) } else { 0 }
      return (todo: todo, key: listKey(todo, filter, timeZone: timeZone), snoozeAt: snoozeAt)
    }
    return SearchText.stableSorted(keyed) { left, right in
      if left.snoozeAt != right.snoozeAt {
        return left.snoozeAt < right.snoozeAt
      } else if left.key != right.key {
        return JavaScriptText.precedes(right.key, left.key)
      } else {
        return JavaScriptText.precedes(left.todo.id, right.todo.id)
      }
    }
    .map { entry in entry.todo }
  }

  /// a todo with new text; the first edit of a row that woke from a snooze keeps it where it sits.
  public static func withText(
    _ todo: Todo, text: String, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    var edited = todo
    edited.text = text
    if matchesFilter(todo, .active, now: now, timeZone: timeZone), let until = todo.snoozeUntil {
      edited.snoozeUntil = nil
      edited.position = nil
      edited.modifiedAt = epoch(until, timeZone)
    }
    return edited
  }

  /// a todo snoozed at `now` until `until` (epoch milliseconds).
  public static func withSnoozed(
    _ todo: Todo, until: Int64, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    var edited = todo
    edited.snoozeUntil = LocalTime.toIso(until, timeZone: timeZone)
    edited.position = nil
    edited.modifiedAt = now
    return edited
  }

  /// flips `pinned`; only an active row also drops its was-snoozed marker.
  public static func withPinToggled(
    _ todo: Todo, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    var edited = todo
    edited.pinned = !todo.pinned
    edited.position = nil
    edited.modifiedAt = now
    if matchesFilter(todo, .active, now: now, timeZone: timeZone) {
      edited.snoozeUntil = nil
    }
    return edited
  }

  /// a todo marked done at `now`, and the next copy it makes if it repeats and hasn't made one.
  public static func withDone(
    _ todo: Todo, now: Int64, newId: String, timeZone: TimeZone = .current
  ) -> TodoCompletion {
    var done = todo
    done.state = .done
    done.snoozeUntil = nil
    done.position = nil
    done.modifiedAt = now
    guard let rule = todo.repeat, !todo.repeatSpawned else {
      return TodoCompletion(done: done, spawned: nil)
    }
    let nowIso = LocalTime.toIso(now, timeZone: timeZone)
    let after =
      if let occurrence = todo.occurrence, JavaScriptText.precedes(nowIso, occurrence) {
        occurrence
      } else {
        nowIso
      }
    let next = TodoRepeatRules.nextOccurrence(rule, after: after)
    done.repeatSpawned = true
    var spawned = newTodo(id: newId, text: todo.text, now: now)
    spawned.snoozeUntil = next
    spawned.pinned = todo.pinned
    spawned.repeat = rule
    spawned.occurrence = next
    return TodoCompletion(done: done, spawned: spawned)
  }

  /// a todo given the rule `draft` at `now`; its snooze, place and copies are left alone.
  public static func withRepeat(
    _ todo: Todo, draft: TodoRepeatDraft, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    var edited = todo
    edited.repeat = TodoRepeatRules.anchorRepeat(
      draft, now: LocalTime.toIso(now, timeZone: timeZone))
    return edited
  }

  /// a done or snoozed todo made active at `now`; unsnoozing one also stops it repeating.
  public static func withReactivated(
    _ todo: Todo, now: Int64, timeZone: TimeZone = .current
  ) -> Todo {
    var edited = todo
    edited.state = .active
    edited.snoozeUntil = nil
    edited.position = nil
    edited.modifiedAt = now
    if isSnoozed(todo, now: now, timeZone: timeZone) {
      edited.repeat = nil
      edited.repeatSpawned = false
      edited.occurrence = nil
    }
    return edited
  }

  /// a todo deleted at `now`: a tombstone with its text blanked.
  public static func withDeleted(_ todo: Todo, now: Int64) -> Todo {
    var edited = todo
    edited.deleted = true
    edited.text = ""
    edited.modifiedAt = now
    return edited
  }
}
