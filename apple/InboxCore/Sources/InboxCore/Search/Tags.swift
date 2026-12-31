import Foundation

/// a `#tag`, as UTF-16 offsets covering the `#` and the name.
public struct TagSpan: Sendable, Hashable, Codable {
  /// offset of the `#`.
  public let start: Int
  /// offset just past the name.
  public let end: Int

  /// make a span from its offsets.
  public init(start: Int, end: Int) {
    self.start = start
    self.end = end
  }
}

/// a `#tag` being typed: `start` is its `#`, the caret ends the name typed so far.
public struct TypedTag: Sendable, Hashable, Codable {
  /// offset of the `#`.
  public let start: Int
  /// the name typed so far, without `#`.
  public let prefix: String

  /// make a typed tag.
  public init(start: Int, prefix: String) {
    self.start = start
    self.prefix = prefix
  }
}

/// a tag's first spelling seen and how many texts use it.
public struct TagCount: Sendable, Hashable {
  /// the first spelling seen, without `#`.
  public let name: String
  /// how many texts use it.
  public let count: Int

  /// make a count.
  public init(name: String, count: Int) {
    self.name = name
    self.count = count
  }
}

/// tag names (without `#`) by lower-cased name, in the order first seen.
public struct TagCounts: Sendable, Hashable {
  /// the lower-cased names, in the order first seen.
  public private(set) var keys: [String] = []
  /// each lower-cased name's count.
  public private(set) var entries: [String: TagCount] = [:]

  /// make empty counts.
  public init() {}

  /// the count under a lower-cased name.
  public subscript(key: String) -> TagCount? { entries[key] }

  /// count one more use of `name` under `key`, keeping the first spelling.
  mutating func add(key: String, name: String) {
    if let entry = entries[key] {
      entries[key] = TagCount(name: entry.name, count: entry.count + 1)
    } else {
      keys.append(key)
      entries[key] = TagCount(name: name, count: 1)
    }
  }
}

/// a text that may hold tags, and when it last changed, as a todo has.
public struct TaggedText: Sendable, Hashable {
  /// the text.
  public let text: String
  /// when it last changed, epoch milliseconds.
  public let modifiedAt: Int64

  /// make a tagged text.
  public init(text: String, modifiedAt: Int64) {
    self.text = text
    self.modifiedAt = modifiedAt
  }
}

/// a tag's first spelling seen and when a text last used it.
public struct TagUse: Sendable, Hashable {
  /// the first spelling seen, without `#`.
  public let name: String
  /// the newest time, epoch milliseconds, a text holding it changed.
  public let usedAt: Int64

  /// make a use.
  public init(name: String, usedAt: Int64) {
    self.name = name
    self.usedAt = usedAt
  }
}

/// tags in use (without `#`) by lower-cased name, in the order first seen.
public struct TagUses: Sendable, Hashable {
  /// the lower-cased names, in the order first seen.
  public private(set) var keys: [String] = []
  /// each lower-cased name's use.
  public private(set) var entries: [String: TagUse] = [:]

  /// make empty uses.
  public init() {}

  /// the use under a lower-cased name.
  public subscript(key: String) -> TagUse? { entries[key] }

  /// note a use of `name` under `key` at `time`, keeping the first spelling and the newest time.
  mutating func add(key: String, name: String, at time: Int64) {
    if let entry = entries[key] {
      entries[key] = TagUse(name: entry.name, usedAt: max(entry.usedAt, time))
    } else {
      keys.append(key)
      entries[key] = TagUse(name: name, usedAt: time)
    }
  }
}

/// text with a tag completed and the caret after it.
public struct TagCompletion: Sendable, Hashable {
  /// the text.
  public let text: String
  /// the caret, a UTF-16 offset.
  public let caret: Int
}

/// what ``Tags/recordTags(_:names:limit:)`` changes in a tag record.
public struct TagRecordChange: Sendable, Hashable {
  /// the keys to set to the time of use, each once, in the order first named.
  public let set: [String]
  /// the keys to remove, oldest first, to keep the record within its limit.
  public let drop: [String]

  /// a tag record change.
  public init(set: [String], drop: [String]) {
    self.set = set
    self.drop = drop
  }
}

/// latr's `#tags` (`shared/src/todos/tags.ts`): parsing, typing, counting, keys and completion.
public enum Tags {
  private static let openers: Set<UInt16> = Set(
    ["(", "[", "{", "\"", "'", "*", "_", "\u{201C}", "\u{2018}", "\u{00AB}"].map { opener in
      opener.utf16.first!
    })
  private static let trailing: Set<UInt32> = [0x5F, 0x2D]

  private static func isNameChar(_ codePoint: UInt32) -> Bool {
    JavaScriptText.isLetter(codePoint) || JavaScriptText.isDecimalDigit(codePoint)
      || JavaScriptText.isMark(codePoint) || trailing.contains(codePoint)
  }

  private static func startsTag(_ previous: UInt16?) -> Bool {
    if let previous {
      return SearchText.isSpace(previous) || openers.contains(previous)
    } else {
      return true
    }
  }

  /// every `#tag` in `text`: a `#` at a word start followed by a name that starts with a letter.
  public static func parseTags(_ text: String) -> [TagSpan] {
    let units = SearchText.units(text)
    if !units.contains(SearchText.hash) { return [] }
    var tags: [TagSpan] = []
    var index = 0
    while index < units.count {
      if units[index] != SearchText.hash || !startsTag(index > 0 ? units[index - 1] : nil) {
        index += 1
        continue
      }
      var end = index + 1
      var lastKept = index + 1
      let leadingLetter =
        JavaScriptText.codePoint(at: end, in: units).map(JavaScriptText.isLetter) ?? false
      while end < units.count {
        guard let codePoint = JavaScriptText.codePoint(at: end, in: units),
          isNameChar(codePoint)
        else { break }
        end += codePoint > 0xFFFF ? 2 : 1
        if !trailing.contains(codePoint) { lastKept = end }
      }
      if leadingLetter { tags.append(TagSpan(start: index, end: lastKept)) }
      index = max(end, index + 1)
    }
    return tags
  }

  /// the tag being typed at the caret: from its `#` to the caret, whatever follows; the name
  /// typed so far starts with a letter.
  public static func typingTag(_ text: String, caret: Int) -> TypedTag? {
    if caret <= 0 { return nil }
    let units = SearchText.units(text)
    let start = SearchText.lastIndexOf(units, SearchText.hash, from: caret - 1)
    if start < 0 || !startsTag(start > 0 ? units[start - 1] : nil) { return nil }
    let upper = min(max(caret, start + 1), units.count)
    var index = start + 1
    while index < upper {
      guard let codePoint = JavaScriptText.codePoint(at: index, in: units) else { break }
      let width = codePoint > 0xFFFF ? 2 : 1
      if index + width > upper || !isNameChar(codePoint) {
        // a pair split by the caret leaves a lone surrogate, which is no name character.
        return nil
      }
      if index == start + 1 && !JavaScriptText.isLetter(codePoint) { return nil }
      index += width
    }
    return TypedTag(start: start, prefix: SearchText.slice(units, start + 1, caret))
  }

  /// how many of `texts` use each tag; a text counts once per tag.
  public static func countTags(_ texts: some Sequence<String>) -> TagCounts {
    var counts = TagCounts()
    for text in texts {
      for name in tagNames(text) {
        counts.add(key: name.lowercased(), name: name)
      }
    }
    return counts
  }

  /// when each tag was last used: the newest `modifiedAt` of the `texts` holding it.
  public static func tagUses(_ texts: some Sequence<TaggedText>) -> TagUses {
    var uses = TagUses()
    for tagged in texts {
      for name in tagNames(tagged.text) {
        uses.add(key: name.lowercased(), name: name, at: tagged.modifiedAt)
      }
    }
    return uses
  }

  private static func tagNames(_ text: String) -> [String] {
    let units = SearchText.units(text)
    var seen: Set<String> = []
    var names: [String] = []
    for tag in parseTags(text) {
      let name = SearchText.slice(units, tag.start + 1, tag.end)
      if seen.insert(name.lowercased()).inserted { names.append(name) }
    }
    return names
  }

  private static func isKeyChar(_ scalar: Unicode.Scalar) -> Bool {
    let value = scalar.value
    return JavaScriptText.isLetter(value) || JavaScriptText.isDecimalDigit(value)
      || JavaScriptText.isMark(value) || value == 0x5F
  }

  private static func trimmedKeyEdges(_ part: String) -> String {
    let scalars = part.unicodeScalars
    let isEdge = { (scalar: Unicode.Scalar) in scalar == "-" || scalar == "_" }
    if let first = scalars.firstIndex(where: { scalar in !isEdge(scalar) }) {
      let last = scalars.lastIndex(where: { scalar in !isEdge(scalar) }) ?? first
      return String(scalars[first...last])
    } else {
      return ""
    }
  }

  /// the key a tag name (without `#`) or a label name matches by: `Read Later` gives `read-later`.
  ///
  /// Lower case, each run of anything but letters, digits, marks and `_` as one `-`, `-` and `_`
  /// trimmed from the ends.
  public static func tagKey(_ name: String) -> String {
    trimmedKeyEdges(
      SearchText.replaceRuns(name.lowercased(), with: "-") { scalar in !isKeyChar(scalar) })
  }

  /// the most entries ``recordTags(_:names:limit:)`` keeps in a tag record.
  public static let tagRecordLimit = 300

  /// known tags starting with `prefix` (ignoring case), the ones in `recent` first, the latest
  /// there first; then the rest most recently used first, then by name.
  ///
  /// `ownText` is the saved text of the todo being edited: its tags are left out, being there
  /// already. A tag spelled exactly as typed is left out too. `offered` adds tags no text uses yet
  /// (the user's labels as tags), after every tag in use that `recent` doesn't hold; one that
  /// matches a tag in use or in `ownText` (by ``tagKey(_:)``) is left out. `recent` (epoch
  /// milliseconds by ``tagKey(_:)``) is when the user last typed or applied each tag or label.
  public static func suggestTags(
    _ uses: TagUses, ownText: String, prefix: String, limit: Int = 5,
    offered: [String] = [], recent: [String: Int64] = [:]
  ) -> [String] {
    let ownNames = tagNames(ownText)
    let own = Set(ownNames.map { name in name.lowercased() })
    let wanted = prefix.lowercased()
    var matches: [(name: String, key: String, recentAt: Int64?, usedAt: Int64?)] = []
    for key in uses.keys {
      guard let entry = uses[key] else { continue }
      if !own.contains(key) && JavaScriptText.startsWith(key, wanted) && key != wanted {
        matches.append((entry.name, key, recent[tagKey(entry.name)], entry.usedAt))
      }
    }
    var taken = Set(ownNames.map(tagKey))
    for key in uses.keys {
      if let entry = uses[key] { taken.insert(tagKey(entry.name)) }
    }
    for name in offered {
      let key = name.lowercased()
      if !taken.insert(tagKey(name)).inserted { continue }
      if JavaScriptText.startsWith(key, wanted) && key != wanted {
        matches.append((name, key, recent[tagKey(name)], nil))
      }
    }
    let sorted = SearchText.stableSorted(matches) { left, right in
      if left.recentAt != right.recentAt {
        return (left.recentAt ?? .min) > (right.recentAt ?? .min)
      } else if left.usedAt != right.usedAt {
        return (left.usedAt ?? .min) > (right.usedAt ?? .min)
      } else {
        return JavaScriptText.precedes(left.key, right.key)
      }
    }
    return sorted.prefix(max(limit, 0)).map { match in match.name }
  }

  /// the tags of `after` that `before` hasn't (matched by ``tagKey(_:)``), as `after` spells
  /// them, in order.
  public static func gainedTags(_ before: String, _ after: String) -> [String] {
    let had = Set(tagNames(before).map(tagKey))
    return tagNames(after).filter { name in !had.contains(tagKey(name)) }
  }

  /// returns what recording that the user typed or applied the tags or labels `names` just now
  /// changes in `record`: each one's ``tagKey(_:)`` is set, a name whose key doesn't start
  /// with a letter left out, and the oldest other entries (ties by key) dropped past `limit`.
  public static func recordTags(
    _ record: [String: Int64], names: [String], limit: Int = tagRecordLimit
  ) -> TagRecordChange {
    var set: [String] = []
    for key in names.map(tagKey) where !set.contains(key) {
      if let first = key.unicodeScalars.first, JavaScriptText.isLetter(first.value) {
        set.append(key)
      }
    }
    let fresh = Set(set)
    let kept = record.filter { entry in !fresh.contains(entry.key) }
    let over = kept.count + set.count - limit
    if over <= 0 {
      return TagRecordChange(set: set, drop: [])
    } else {
      let oldest = kept.sorted { left, right in
        left.value != right.value
          ? left.value < right.value : JavaScriptText.precedes(left.key, right.key)
      }
      return TagRecordChange(set: set, drop: oldest.prefix(over).map(\.key))
    }
  }

  /// `record` with a ``recordTags(_:names:limit:)`` change applied, its keys set to `now`.
  public static func withTagRecord(
    _ record: [String: Int64], change: TagRecordChange, now: Int64
  ) -> [String: Int64] {
    var next = record
    for key in change.drop { next[key] = nil }
    for key in change.set { next[key] = now }
    return next
  }

  /// `text` with the typed tag replaced by `#name` and a space, caret after the space.
  public static func completeTag(
    _ text: String, typed: TypedTag, caret: Int, name: String
  ) -> TagCompletion {
    let units = SearchText.units(text)
    let before = SearchText.slice(units, 0, typed.start)
    let after = SearchText.slice(units, caret)
    let tag = "#\(name)"
    let newCaret = SearchText.length(before) + SearchText.length(tag) + 1
    if JavaScriptText.startsWith(after, " ") {
      return TagCompletion(text: before + tag + after, caret: newCaret)
    } else {
      return TagCompletion(text: "\(before)\(tag) \(after)", caret: newCaret)
    }
  }
}
