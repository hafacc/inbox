import Foundation

/// something with a todo's text, as search and label lists read it.
public protocol TodoTextHolder {
  /// text with latr's inline style markers kept.
  var text: String { get }
}

/// one heading of a todo list and its rows.
public struct TodoBucket: Sendable, Hashable {
  /// the heading.
  public let label: String
  /// its rows, in list order.
  public var todos: [Todo]
  /// whether it is the Pinned bucket, which only pinned rows move within.
  public let pinned: Bool
  /// the earliest time a row under a date heading can have; nil when the bucket isn't one.
  public let floor: Int64?
  /// the time rows under a date heading are before; nil for Today, which runs to now.
  public let ceiling: Int64?

  /// make a bucket.
  public init(label: String, todos: [Todo], pinned: Bool, floor: Int64?, ceiling: Int64?) {
    self.label = label
    self.todos = todos
    self.pinned = pinned
    self.floor = floor
    self.ceiling = ceiling
  }
}

/// where a row is dropped: a bucket, and an index among that bucket's other rows.
public struct TodoDropSlot: Sendable, Hashable, Codable {
  /// the bucket's index.
  public let bucket: Int
  /// the index among the bucket's rows other than the one moving.
  public let index: Int

  /// make a slot.
  public init(bucket: Int, index: Int) {
    self.bucket = bucket
    self.index = index
  }
}

/// latr's Active list (`shared/src/todos/list.ts`): date headings, moves, held edits and search.
public enum TodoList {
  static func calendar(_ timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  static func date(_ epoch: Int64) -> Date {
    Date(timeIntervalSince1970: TimeInterval(epoch) / 1000)
  }

  static func epoch(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }

  static func startOfDay(_ epoch: Int64, _ calendar: Calendar) -> Int64 {
    Self.epoch(calendar.startOfDay(for: date(epoch)))
  }

  static func daysFrom(_ dayStart: Int64, _ days: Int, _ calendar: Calendar) -> Int64 {
    epoch(calendar.date(byAdding: .day, value: days, to: date(dayStart)) ?? date(dayStart))
  }

  /// active todos, already sorted, under their headings: Pinned, then by date, keeping order.
  public static func groupActive(
    _ sorted: [Todo], now: Int64, timeZone: TimeZone = .current
  ) -> [TodoBucket] {
    let calendar = calendar(timeZone)
    let today = startOfDay(now, calendar)
    let yesterday = daysFrom(today, -1, calendar)
    let weekAgo = daysFrom(today, -6, calendar)
    var dated = [
      TodoBucket(label: "Today", todos: [], pinned: false, floor: today, ceiling: nil),
      TodoBucket(label: "Yesterday", todos: [], pinned: false, floor: yesterday, ceiling: today),
      TodoBucket(
        label: "This week", todos: [], pinned: false, floor: weekAgo, ceiling: yesterday),
      TodoBucket(label: "Earlier", todos: [], pinned: false, floor: 0, ceiling: weekAgo),
    ]
    for todo in sorted where !todo.pinned {
      let at = TodoPosition.keyTime(TodoRules.activeKey(todo, timeZone: timeZone))
      let index =
        dated.firstIndex { candidate in candidate.floor.map { floor in at >= floor } ?? false }
        ?? 3
      dated[index].todos.append(todo)
    }
    let pinned = sorted.filter { todo in todo.pinned }
    var buckets: [TodoBucket] = []
    if !pinned.isEmpty {
      buckets.append(
        TodoBucket(label: "Pinned", todos: pinned, pinned: true, floor: nil, ceiling: nil))
    }
    buckets.append(contentsOf: dated.filter { bucket in !bucket.todos.isEmpty })
    return buckets
  }

  /// the slot a row is in now, or nil when it isn't in `buckets`.
  public static func slotOf(_ buckets: [TodoBucket], id: String) -> TodoDropSlot? {
    for (bucket, entry) in buckets.enumerated() {
      if let index = entry.todos.firstIndex(where: { todo in todo.id == id }) {
        return TodoDropSlot(bucket: bucket, index: index)
      }
    }
    return nil
  }

  /// the todo as dropping it at `slot` leaves it.
  ///
  /// Returns the todo unchanged when the slot is where the row already is, and nil when the row
  /// can't go there: an unpinned row among pinned ones, or the reverse. `buckets` is the Active
  /// list as shown, from ``groupActive(_:now:timeZone:)``.
  public static func planMove(
    _ todo: Todo, buckets: [TodoBucket], slot: TodoDropSlot, now: Int64,
    timeZone: TimeZone = .current
  ) -> Todo? {
    guard let current = slotOf(buckets, id: todo.id), buckets.indices.contains(slot.bucket)
    else { return nil }
    if current == slot { return todo }
    let bucket = buckets[slot.bucket]
    let others = bucket.todos.filter { other in other.id != todo.id }
    let above = others.indices.contains(slot.index - 1) ? others[slot.index - 1] : nil
    let below = others.indices.contains(slot.index) ? others[slot.index] : nil
    if bucket.pinned != todo.pinned { return nil }
    let key = { (entry: Todo) in TodoRules.activeKey(entry, timeZone: timeZone) }
    // under a date heading, the top and the bottom go halfway to the heading's edge.
    let position: String?
    if let above, let below {
      position = TodoPosition.positionBetween(key(below), key(above), id: todo.id)
    } else if let below {
      let low = key(below)
      let edge = bucket.floor == nil ? nil : TodoPosition.timeKey(bucket.ceiling ?? now)
      position =
        edge.flatMap { edge in TodoPosition.positionBetween(low, edge, id: todo.id) }
        ?? TodoPosition.positionAbove(low, id: todo.id)
    } else if let above {
      let high = key(above)
      position =
        bucket.floor.flatMap { floor in
          TodoPosition.positionBetween(TodoPosition.timeKey(floor), high, id: todo.id)
        } ?? TodoPosition.positionBelow(high, id: todo.id)
    } else {
      return nil
    }
    guard let position else { return nil }
    var moved = todo
    moved.position = position
    moved.modifiedAt = now
    if !TodoRules.isSnoozed(todo, now: now, timeZone: timeZone) {
      moved.snoozeUntil = nil
    }
    return moved
  }

  /// the copy of a todo being edited that the list places it by, so its row stays put until it
  /// loses focus.
  ///
  /// `held` is the copy so far, `previous` and `live` the stored todo before and after a change. A
  /// text change keeps the held text and place; any other change (a pin, say) is taken, text
  /// aside.
  public static func heldInPlace(_ held: Todo, previous: Todo, live: Todo) -> Todo {
    var shown = live
    shown.text = held.text
    if live.text != previous.text {
      shown.snoozeUntil = held.snoozeUntil
      shown.position = held.position
      shown.modifiedAt = held.modifiedAt
    }
    return shown
  }

  private static func isWordUnit(_ unit: UInt16) -> Bool {
    SearchText.isWordUnit(unit)
  }

  // whether `word` starts somewhere in `haystack` not right after an ASCII word character, as
  // `\bword` (for a word starting with one) and `(?<!\w)word` do.
  private static func startsWord(_ word: [UInt16], in haystack: [UInt16]) -> Bool {
    if word.isEmpty || word.count > haystack.count { return false }
    for start in 0...(haystack.count - word.count)
    where (start == 0 || !isWordUnit(haystack[start - 1]))
      && haystack[start..<(start + word.count)].elementsEqual(word)
    {
      return true
    }
    return false
  }

  /// the items whose text (markers removed) has a word starting with one of the query's words.
  ///
  /// Most words matched first, otherwise in the order given. An empty query keeps them all.
  public static func rankBySearch<Item: TodoTextHolder>(_ todos: [Item], query: String) -> [Item] {
    let words = SearchText.split(JavaScriptText.trim(query).lowercased()) { scalar in
      JavaScriptText.isWhitespace(scalar)
    }
    .filter { word in !word.isEmpty }
    .map { word in Array(word.utf16) }
    if words.isEmpty { return todos }
    var scored: [(todo: Item, score: Int)] = []
    for todo in todos {
      let haystack = Array(InlineStyles.plainText(todo.text).lowercased().utf16)
      let score = words.filter { word in startsWord(word, in: haystack) }.count
      if score > 0 { scored.append((todo, score)) }
    }
    return SearchText.stableSorted(scored) { left, right in left.score > right.score }
      .map { entry in entry.todo }
  }
}
