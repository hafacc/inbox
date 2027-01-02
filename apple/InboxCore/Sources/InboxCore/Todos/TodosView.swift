import Foundation

/// where an open email's todo sat in the Todos view when the email opened.
public struct TodosViewPlace: Sendable, Hashable, Codable {
  /// the date it sorted by, epoch milliseconds.
  public let date: Int64
  /// whether it sat under Pinned.
  public let pinned: Bool

  /// make a place.
  public init(date: Int64, pinned: Bool) {
    self.date = date
    self.pinned = pinned
  }
}

/// an email with a todo, as the Todos view reads it: its own state, which is its todo's.
public struct TodosViewEmail<Email: Sendable>: Sendable {
  /// the email (a list row), handed back as it is.
  public let email: Email
  /// its todo.
  public let todo: EmailTodo
  /// whether it is in Gmail's inbox.
  public let inbox: Bool
  /// whether its snooze is still ahead.
  public let snoozed: Bool
  /// whether it is pinned (starred).
  public let pinned: Bool
  /// its date in a list, epoch milliseconds: its latest received message, or a woken snooze's
  /// wake time.
  public let sortDate: Int64
  /// where it sat when it opened, while it is open (or its close still plays): it stays there.
  public let held: TodosViewPlace?

  /// make a view email.
  public init(
    email: Email, todo: EmailTodo, inbox: Bool, snoozed: Bool, pinned: Bool, sortDate: Int64,
    held: TodosViewPlace? = nil
  ) {
    self.email = email
    self.todo = todo
    self.inbox = inbox
    self.snoozed = snoozed
    self.pinned = pinned
    self.sortDate = sortDate
    self.held = held
  }
}

/// one row of the Todos view: a todo of its own, or an email's todo.
public enum TodosViewEntry<Email: Sendable>: Sendable {
  /// a todo of its own.
  case todo(Todo)
  /// an email's todo, with its email.
  case email(Email, EmailTodo)
}

extension TodosViewEntry: Equatable where Email: Equatable {}
extension TodosViewEntry: Hashable where Email: Hashable {}

/// one heading of the Todos view and its rows, in list order.
public struct TodosViewBucket<Email: Sendable>: Sendable {
  /// the heading.
  public let label: String
  /// whether it is the Pinned heading.
  public let pinned: Bool
  /// its rows.
  public var entries: [TodosViewEntry<Email>]
}

extension TodosViewBucket: Equatable where Email: Equatable {}
extension TodosViewBucket: Hashable where Email: Hashable {}

/// what the Todos view lists (`shared/src/todos/todos-view.ts`): the active todos of their own
/// and the todos on emails whose email is active, under latr's headings.
public enum TodosView {
  private static let headings = ["Pinned", "Today", "Yesterday", "This week", "Earlier"]

  // latr's date heading for a row dated `at`, as `groupActive` heads them.
  private static func dateHeading(_ at: Int64, now: Int64, calendar: Calendar) -> String {
    let today = TodoList.startOfDay(now, calendar)
    if at >= today {
      return "Today"
    } else if at >= TodoList.daysFrom(today, -1, calendar) {
      return "Yesterday"
    } else if at >= TodoList.daysFrom(today, -6, calendar) {
      return "This week"
    } else {
      return "Earlier"
    }
  }

  /// the Todos view's rows under their headings.
  ///
  /// Each active todo of its own (as ``TodoList/groupActive(_:now:timeZone:)`` lists them), and
  /// each email's todo whose email is in the inbox and not snoozed, pinned when its email is,
  /// dated by its email; an open one (`held`) stays where it sat when it opened. Pinned first,
  /// then Today, Yesterday, This week and Earlier; newest first under each, ties by id.
  public static func todosView<Email: Sendable>(
    _ todos: [Todo], emails: [TodosViewEmail<Email>], now: Int64, timeZone: TimeZone = .current
  ) -> [TodosViewBucket<Email>] {
    typealias Keyed = (entry: TodosViewEntry<Email>, key: String, id: String, pinned: Bool)
    let ownTodos: [Keyed] =
      todos
      .filter { todo in TodoRules.matchesFilter(todo, .active, now: now, timeZone: timeZone) }
      .map { todo in
        (.todo(todo), TodoRules.activeKey(todo, timeZone: timeZone), todo.id, todo.pinned)
      }
    let emailTodos: [Keyed] =
      emails
      .filter { email in email.held != nil || (email.inbox && !email.snoozed) }
      .map { email in
        let key =
          TodoPosition.timeKey(email.held?.date ?? email.sortDate)
          + TodoPosition.idKey(email.todo.threadId)
        return (
          .email(email.email, email.todo), key, email.todo.id, email.held?.pinned ?? email.pinned
        )
      }
    let keyed = SearchText.stableSorted(ownTodos + emailTodos) { left, right in
      if left.key == right.key {
        return JavaScriptText.precedes(left.id, right.id)
      } else {
        return JavaScriptText.precedes(right.key, left.key)
      }
    }
    let calendar = TodoList.calendar(timeZone)
    var byHeading: [String: [TodosViewEntry<Email>]] = [:]
    for item in keyed {
      let label =
        item.pinned
        ? "Pinned" : dateHeading(TodoPosition.keyTime(item.key), now: now, calendar: calendar)
      byHeading[label, default: []].append(item.entry)
    }
    return headings.compactMap { label in
      byHeading[label].map { entries in
        TodosViewBucket(label: label, pinned: label == "Pinned", entries: entries)
      }
    }
  }

  /// the Todos view's headings and rows as far as `limit` rows reach.
  public static func limitTodosView<Email: Sendable>(
    _ buckets: [TodosViewBucket<Email>], limit: Int
  ) -> [TodosViewBucket<Email>] {
    var shown: [TodosViewBucket<Email>] = []
    var left = limit
    for bucket in buckets {
      if left <= 0 { break }
      if bucket.entries.count <= left {
        shown.append(bucket)
      } else {
        var cut = bucket
        cut.entries = Array(bucket.entries.prefix(left))
        shown.append(cut)
      }
      left -= bucket.entries.count
    }
    return shown
  }

  /// how many rows the Todos view has under all its headings.
  public static func todosViewCount<Email: Sendable>(_ buckets: [TodosViewBucket<Email>]) -> Int {
    buckets.reduce(0) { count, bucket in count + bucket.entries.count }
  }

  /// where `email` sits in the Todos view now, to hold while it is open; nil when it isn't
  /// listed.
  public static func todosViewPlace<Email: Sendable>(
    _ email: TodosViewEmail<Email>
  ) -> TodosViewPlace? {
    if let held = email.held {
      return held
    } else if email.inbox && !email.snoozed {
      return TodosViewPlace(date: email.sortDate, pinned: email.pinned)
    } else {
      return nil
    }
  }
}
