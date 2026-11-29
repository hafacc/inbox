import Foundation

/// a Gmail label as tags read it.
public protocol TagNamedLabel: Sendable {
  /// gmail label id.
  var id: String { get }
  /// full name, `/` between nested parts.
  var name: String { get }
  /// `user` for the user's own labels, `system` for Gmail's.
  var type: String { get }
}

/// a Gmail label as tags read it, when the caller has no label type of its own.
public struct TagLabel: TagNamedLabel, Hashable, Codable {
  /// gmail label id.
  public let id: String
  /// full name, `/` between nested parts.
  public let name: String
  /// `user` for the user's own labels, `system` for Gmail's.
  public let type: String

  /// make a label.
  public init(id: String, name: String, type: String) {
    self.id = id
    self.name = name
    self.type = type
  }
}

/// user labels by the key of the tag that names them, each key's labels in name order.
public typealias LabelTags<Label: TagNamedLabel> = [String: [Label]]

/// the user's labels by the tags that name them (`shared/src/todos/tag-index.ts`).
public enum TagIndex {
  /// a label's name as a tag, without `#` (its tag key); nil when no tag can name it: a nested
  /// label (a `/` in its name) or one whose key doesn't start with a letter.
  public static func labelTag(_ name: String) -> String? {
    if name.contains("/") { return nil }
    let key = Tags.tagKey(name)
    return key.unicodeScalars.first.map { scalar in JavaScriptText.isLetter(scalar.value) } == true
      ? key : nil
  }

  private static func byName(_ left: some TagNamedLabel, _ right: some TagNamedLabel) -> Bool {
    let leftFolded = left.name.lowercased()
    let rightFolded = right.name.lowercased()
    if JavaScriptText.compare(leftFolded, rightFolded) != 0 {
      return JavaScriptText.precedes(leftFolded, rightFolded)
    } else {
      return JavaScriptText.precedes(left.name, right.name)
    }
  }

  /// the user labels of `labels` that a tag can name, by that tag's key.
  public static func labelTags<Label: TagNamedLabel>(_ labels: [Label]) -> LabelTags<Label> {
    var index: LabelTags<Label> = [:]
    for label in SearchText.stableSorted(labels, by: byName) {
      if label.type != "user" { continue }
      guard let tag = labelTag(label.name) else { continue }
      index[tag, default: []].append(label)
    }
    return index
  }

  /// the tags `index` can offer as a `#tag` is typed, one per key, in key order.
  public static func labelTagNames<Label: TagNamedLabel>(_ index: LabelTags<Label>) -> [String] {
    index.keys.sorted(by: JavaScriptText.precedes)
  }

  /// the label a tag (without `#`) names, the first by name when several do; nil when none does.
  public static func tagLabel<Label: TagNamedLabel>(
    _ index: LabelTags<Label>, name: String
  ) -> Label? {
    index[Tags.tagKey(name)]?.first
  }

  /// the ids of the labels the tags in `text` name, in the order the tags come, each once.
  public static func todoLabelIds<Label: TagNamedLabel>(
    _ text: String, index: LabelTags<Label>
  ) -> [String] {
    let units = SearchText.units(text)
    var ids: [String] = []
    for span in Tags.parseTags(text) {
      let named = index[Tags.tagKey(SearchText.slice(units, span.start + 1, span.end))] ?? []
      for label in named where !ids.contains(label.id) {
        ids.append(label.id)
      }
    }
    return ids
  }
}
