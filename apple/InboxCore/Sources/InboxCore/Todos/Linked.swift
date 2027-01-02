import Foundation

/// an email todo's stored fields, as `users/{uid}/todos/{threadId}` holds them, without the doc id
/// and the server-set `serverModifiedAt`.
public struct EmailTodoFields: Sendable, Hashable, Codable {
  /// the Gmail thread it is on, the same as the doc id.
  public var threadId: String
  /// text with latr's inline style markers kept.
  public var text: String
  /// when it was made, epoch milliseconds.
  public var createdAt: Int64
  /// when it was last changed, epoch milliseconds.
  public var modifiedAt: Int64
  /// a tombstone: deletes keep the doc so a device's stale copy can't bring it back.
  public var deleted: Bool

  /// make fields from their values.
  public init(threadId: String, text: String, createdAt: Int64, modifiedAt: Int64, deleted: Bool) {
    self.threadId = threadId
    self.text = text
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
    self.deleted = deleted
  }

  /// the fields as Firestore stores them.
  public var data: [String: JSONValue] {
    [
      "threadId": .string(threadId), "text": .string(text),
      "createdAt": .number(Double(createdAt)), "modifiedAt": .number(Double(modifiedAt)),
      "deleted": .bool(deleted),
    ]
  }
}

/// a todo on an email: its text and bookkeeping; whether it is done, snoozed or pinned is its
/// email's, never stored on the todo.
public struct EmailTodo: Sendable, Hashable, Codable, TodoTextHolder {
  /// doc id: the Gmail thread id, so an email has at most one todo.
  public var id: String
  /// the Gmail thread it is on, the same as `id`.
  public var threadId: String
  /// text with latr's inline style markers kept.
  public var text: String
  /// when it was made, epoch milliseconds.
  public var createdAt: Int64
  /// when it was last changed, epoch milliseconds.
  public var modifiedAt: Int64
  /// a tombstone: deletes keep the doc so a device's stale copy can't bring it back.
  public var deleted: Bool

  /// make an email todo from its fields.
  public init(
    id: String, threadId: String, text: String, createdAt: Int64, modifiedAt: Int64,
    deleted: Bool
  ) {
    self.id = id
    self.threadId = threadId
    self.text = text
    self.createdAt = createdAt
    self.modifiedAt = modifiedAt
    self.deleted = deleted
  }

  /// everything the doc stores: the todo without its id.
  public var fields: EmailTodoFields {
    EmailTodoFields(
      threadId: threadId, text: text, createdAt: createdAt, modifiedAt: modifiedAt,
      deleted: deleted)
  }
}

/// the email todo Add todo opens, and whether it is new (saved once it has text).
public struct EmailTodoEdit: Sendable, Hashable {
  /// the todo to edit.
  public let todo: EmailTodo
  /// whether it is new, not yet stored.
  public let fresh: Bool
}

/// todos on an email (`shared/src/todos/linked.ts`): an email's todo holds only its text, its doc
/// id its thread id.
public enum LinkedTodos {
  /// whether a stored todo doc is one on an email: it carries a non-empty `threadId`.
  public static func isEmailTodoDoc(_ data: [String: JSONValue]) -> Bool {
    if let threadId = data["threadId"]?.stringValue {
      return !threadId.isEmpty
    } else {
      return false
    }
  }

  private static func readTime(_ value: JSONValue?, or now: Int64) -> Int64 {
    if let number = value?.doubleValue, number.isFinite {
      return Int64(number.rounded(.towardZero))
    } else {
      return now
    }
  }

  /// a stored todo on an email, its doc id its thread; missing times read as `now`.
  public static func readEmailTodo(id: String, data: [String: JSONValue], now: Int64) -> EmailTodo {
    EmailTodo(
      id: id, threadId: id, text: data["text"]?.stringValue ?? "",
      createdAt: readTime(data["createdAt"], or: now),
      modifiedAt: readTime(data["modifiedAt"], or: now),
      deleted: data["deleted"]?.boolValue == true)
  }

  /// a new todo on the email `threadId`.
  public static func newEmailTodo(threadId: String, text: String, now: Int64) -> EmailTodo {
    EmailTodo(
      id: threadId, threadId: threadId, text: text, createdAt: now, modifiedAt: now,
      deleted: false)
  }

  /// what a write stores for `todo`; the store adds `serverModifiedAt`.
  public static func emailTodoFields(_ todo: EmailTodo) -> EmailTodoFields {
    todo.fields
  }

  /// an email's todo with new text; `modifiedAt` waits for the edit to end.
  public static func withEmailTodoText(_ todo: EmailTodo, text: String) -> EmailTodo {
    var edited = todo
    edited.text = text
    return edited
  }

  /// an email's todo as editing it ends at `now`; changed text stamps `modifiedAt`, once.
  ///
  /// `startText` is its text when editing began, nil for one new in this edit.
  public static func emailTodoEditEnded(
    _ todo: EmailTodo, startText: String?, now: Int64
  ) -> EmailTodo {
    if let startText, todo.text != startText {
      var ended = todo
      ended.modifiedAt = now
      return ended
    } else {
      return todo
    }
  }

  /// an email's todo deleted at `now`: a tombstone with its text blanked.
  public static func withEmailTodoDeleted(_ todo: EmailTodo, now: Int64) -> EmailTodo {
    var deleted = todo
    deleted.deleted = true
    deleted.text = ""
    deleted.modifiedAt = now
    return deleted
  }

  /// per Gmail thread id, the live todo of that email.
  public static func emailTodosByThread(_ todos: [EmailTodo]) -> [String: EmailTodo] {
    var byThread: [String: EmailTodo] = [:]
    for todo in todos where !todo.deleted {
      byThread[todo.threadId] = todo
    }
    return byThread
  }

  /// the todo a row shows: that of the first of its Gmail threads (`threadIds`, lead first, as a
  /// joined row holds them) that has one, or nil.
  public static func rowEmailTodo(
    _ byThread: [String: EmailTodo], threadIds: [String]
  ) -> EmailTodo? {
    for threadId in threadIds {
      if let todo = byThread[threadId] { return todo }
    }
    return nil
  }

  /// the todo Add todo opens on a row (`threadIds`, lead first).
  ///
  /// The one it has, as an email has one, else a new, empty one on its lead, saved once it has
  /// text.
  public static func emailTodoToEdit(
    _ byThread: [String: EmailTodo], threadIds: [String], now: Int64
  ) -> EmailTodoEdit {
    if let existing = rowEmailTodo(byThread, threadIds: threadIds) {
      return EmailTodoEdit(todo: existing, fresh: false)
    } else {
      return EmailTodoEdit(
        todo: newEmailTodo(threadId: threadIds.first ?? "", text: "", now: now), fresh: true)
    }
  }
}
