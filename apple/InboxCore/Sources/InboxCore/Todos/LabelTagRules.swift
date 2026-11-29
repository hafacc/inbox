import Foundation

/// a tag in use that names no label, and the name of the Gmail label that would.
public struct UnlabeledTag: Sendable, Hashable, Codable {
  /// the tag, without `#`.
  public let tag: String
  /// the label to make for it: the tag as written.
  public let label: String

  /// make an unlabeled tag.
  public init(tag: String, label: String) {
    self.tag = tag
    self.label = label
  }
}

/// a label chosen in the label sheet for selected todos: whether their texts name it, and what
/// choosing it writes.
public struct TagChoice: Sendable, Hashable {
  /// whether every, some or none of the texts name the label.
  public let state: LabelChoiceState
  /// each todo whose text changes, with its new text, in the order given.
  public let edits: [TodoTextEdit]
  /// whether there are todos and the label's name can't be a tag (no letter, say), so none changes.
  public let untaggable: Bool

  /// make a tag choice.
  public init(state: LabelChoiceState, edits: [TodoTextEdit], untaggable: Bool = false) {
    self.state = state
    self.edits = edits
    self.untaggable = untaggable
  }
}

/// a todo's new text.
public struct TodoTextEdit: Sendable, Hashable {
  /// the todo's id.
  public let id: String
  /// its new text.
  public let text: String

  /// make an edit.
  public init(id: String, text: String) {
    self.id = id
    self.text = text
  }
}

/// a todo's `#tags` read as the user's own Gmail labels (`shared/src/todos/label-tags.ts`).
///
/// A tag names a label when their tag keys agree, so `#read-later` names "Read Later". Only
/// top-level user labels count, never nested ones. The index itself is ``TagIndex``.
public enum LabelTagRules {
  /// the todos whose text names the label `labelId`, in their order: a label's own list.
  public static func labelTodos<Item: TodoTextHolder, Label: TagNamedLabel>(
    _ todos: [Item], labelId: String, index: LabelTags<Label>
  ) -> [Item] {
    todos.filter { todo in TagIndex.todoLabelIds(todo.text, index: index).contains(labelId) }
  }

  /// the tags `texts` use that name no user label of `labels`, one per tag key, in key order.
  ///
  /// Each is spelled as most texts spell it, ignoring case, as first written (the first seen of
  /// those tied), with the name of the label that would answer to it, the tag as written. A tag
  /// whose label name another label (Gmail's own included) has already is left out, as Gmail
  /// wouldn't make it.
  public static func unlabeledTags<Label: TagNamedLabel>(
    _ texts: some Sequence<String>, labels: [Label]
  ) -> [UnlabeledTag] {
    let index = TagIndex.labelTags(labels)
    let counts = Tags.countTags(texts)
    var byKey: [String: TagCount] = [:]
    for name in counts.keys {
      guard let entry = counts[name] else { continue }
      let key = Tags.tagKey(entry.name)
      if let best = byKey[key], entry.count <= best.count { continue }
      byKey[key] = entry
    }
    let named = labels.map { label in NamedLabel(id: label.id, name: label.name, type: label.type) }
    return byKey.keys.filter { key in index[key] == nil }
      .sorted(by: JavaScriptText.precedes)
      .compactMap { key in byKey[key] }
      .map { entry in UnlabeledTag(tag: entry.name, label: entry.name) }
      .filter { unlabeled in LabelNames.labelNameError(named, name: unlabeled.label) == nil }
  }

  /// whether `text` names a label that Gmail's `label:` takes as `value`.
  public static func namesLabelQuery<Label: TagNamedLabel>(
    _ text: String, index: LabelTags<Label>, value: String
  ) -> Bool {
    let wanted = Search.labelQueryValue(value)
    let units = Array(text.utf16)
    for span in Tags.parseTags(text) {
      let named = index[Tags.tagKey(SearchText.slice(units, span.start + 1, span.end))] ?? []
      if named.contains(where: { label in Search.labelQueryValue(label.name) == wanted }) {
        return true
      }
    }
    return false
  }

  /// `text` with the tags naming the label `oldName` renamed to name `newName`.
  ///
  /// A renamed tag is spelled as ``TagIndex/labelTag(_:)`` has it. Text is left as it is when
  /// either name can't be a tag (a nested label has none, so a label moved under another leaves
  /// its tags naming nothing).
  public static func renameTags(_ text: String, oldName: String, newName: String) -> String {
    guard let oldKey = TagIndex.labelTag(oldName), let newTag = TagIndex.labelTag(newName),
      oldKey != newTag
    else { return text }
    let units = Array(text.utf16)
    var renamed = units
    for span in Tags.parseTags(text).reversed()
    where Tags.tagKey(SearchText.slice(units, span.start + 1, span.end)) == oldKey {
      renamed.replaceSubrange((span.start + 1)..<span.end, with: newTag.utf16)
    }
    return JavaScriptText.string(renamed)
  }

  // whether `text` has a tag whose key is `key`.
  private static func hasTagKey(_ text: String, _ key: String) -> Bool {
    let units = Array(text.utf16)
    return Tags.parseTags(text).contains { span in
      Tags.tagKey(SearchText.slice(units, span.start + 1, span.end)) == key
    }
  }

  /// `text` with a tag naming the label `labelName` added at its end, after a space.
  ///
  /// The tag is spelled as ``TagIndex/labelTag(_:)`` has it; the text is left as it is when a tag
  /// already names the label or the name can't be a tag.
  public static func addLabelTag(_ text: String, labelName: String) -> String {
    if let tag = TagIndex.labelTag(labelName), !hasTagKey(text, tag) {
      let kept = JavaScriptText.trimEnd(text)
      return kept.isEmpty ? "#\(tag)" : "\(kept) #\(tag)"
    } else {
      return text
    }
  }

  /// `text` without the tags naming the label `labelName`, each taking one space beside it along.
  ///
  /// The text is left as it is when that would leave no text, or the name can't be a tag.
  public static func removeLabelTag(_ text: String, labelName: String) -> String {
    guard let key = TagIndex.labelTag(labelName) else { return text }
    let units = Array(text.utf16)
    var removed = units
    func isSpace(_ position: Int) -> Bool {
      removed.indices.contains(position) && SearchText.isSpace(removed[position])
    }
    for span in Tags.parseTags(text).reversed() {
      guard Tags.tagKey(SearchText.slice(units, span.start + 1, span.end)) == key else { continue }
      removed.removeSubrange(span.start..<span.end)
      let hasBefore = span.start > 0
      let hasAfter = span.start < removed.count
      if isSpace(span.start - 1) && (!hasAfter || isSpace(span.start)) {
        removed.remove(at: span.start - 1)
      } else if !hasBefore && isSpace(span.start) {
        removed.removeFirst()
      }
    }
    let result = JavaScriptText.string(removed)
    return JavaScriptText.trim(result).isEmpty ? text : result
  }

  /// the label `labelName` chosen for `todos` (each id with its text), as the label sheet does for threads.
  ///
  /// When every text names it, choosing it takes its tags out of each
  /// (``removeLabelTag(_:labelName:)``); otherwise it adds one to each text without it
  /// (``addLabelTag(_:labelName:)``).
  public static func labelTagChoice(
    _ todos: [(id: String, text: String)], labelName: String
  ) -> TagChoice {
    let key = TagIndex.labelTag(labelName)
    let carrying = key.map { key in todos.filter { todo in hasTagKey(todo.text, key) }.count } ?? 0
    let all = !todos.isEmpty && carrying == todos.count
    let edits = todos.compactMap { todo -> TodoTextEdit? in
      let text =
        all
        ? removeLabelTag(todo.text, labelName: labelName)
        : addLabelTag(todo.text, labelName: labelName)
      return text == todo.text ? nil : TodoTextEdit(id: todo.id, text: text)
    }
    return TagChoice(
      state: all ? .all : carrying == 0 ? .none : .some, edits: edits,
      untaggable: key == nil && !todos.isEmpty)
  }

  /// the Gmail threads a list adds for their todos.
  ///
  /// Each of `threadIds` (the emails whose todo the list shows through its text) that `listed`
  /// doesn't hold, each once, in order. Its row shows, the todo inside, though Gmail doesn't give
  /// the thread the label or match it to the search.
  public static func taggedThreadIds(_ threadIds: [String], listed: [String]) -> [String] {
    var held = Set(listed)
    var ids: [String] = []
    for threadId in threadIds where held.insert(threadId).inserted {
      ids.append(threadId)
    }
    return ids
  }

  /// `filter` as it checks a thread added by ``taggedThreadIds(_:listed:)``: no user label of
  /// `index` required.
  public static func taggedFilter<Label: TagNamedLabel>(
    _ filter: ViewFilter, index: LabelTags<Label>
  ) -> ViewFilter {
    let tagged = Set(index.values.flatMap { labels in labels.map { label in label.id } })
    return ViewFilter(
      requires: filter.requires.filter { id in !tagged.contains(id) }, excludes: filter.excludes,
      snoozed: filter.snoozed, inbox: filter.inbox)
  }
}
