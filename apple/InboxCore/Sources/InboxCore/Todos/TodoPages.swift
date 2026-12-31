import Foundation

/// the todos a list shows of a longer list, and how many it leaves out.
public struct TodoPage: Sendable, Hashable {
  /// the todos shown, in order.
  public let shown: [Todo]
  /// how many are left out until "show more".
  public let hidden: Int
}

/// how far a list of todos shows (`shared/src/todos/pages.ts`): a page at a time, and in a paged
/// thread list only the todos its loaded threads reach.
public enum TodoPages {
  /// how many todos a list shows at first, and how many more each time its end scrolls into view.
  public static let pageSize = 100

  /// the most todos a list shows after `pages` pages: ``pageSize`` each.
  public static func todoLimit(_ pages: Int) -> Int {
    max(1, pages) * pageSize
  }

  /// the first `limit` of `todos` a list shows, and how many it leaves out until "show more".
  public static func pageTodos(_ todos: [Todo], limit: Int) -> TodoPage {
    // a negative limit counts from the end, as `slice` does.
    let shown = limit < 0 ? todos.dropLast(-limit) : todos.prefix(limit)
    return TodoPage(shown: Array(shown), hidden: max(0, todos.count - limit))
  }

  /// the first `limit` rows of `buckets`, in order; a bucket left with none is dropped.
  public static func limitBuckets(_ buckets: [TodoBucket], limit: Int) -> [TodoBucket] {
    var shown: [TodoBucket] = []
    var left = limit
    for bucket in buckets {
      if left <= 0 { break }
      if bucket.todos.count <= left {
        shown.append(bucket)
      } else {
        var cut = bucket
        cut.todos = Array(bucket.todos.prefix(left))
        shown.append(cut)
      }
      left -= bucket.todos.count
    }
    return shown
  }

  /// the todos a paged list (Done, a search) shows among its threads.
  ///
  /// While older threads are still to load (`more`), only those no older than the oldest loaded
  /// thread (`oldestShown`, by ``TodoRules/todoListDate(_:timeZone:)``), so each page of threads
  /// brings its own.
  public static func todosLoaded(
    _ todos: [Todo], oldestShown: Int64, more: Bool, timeZone: TimeZone = .current
  ) -> [Todo] {
    if more {
      return todos.filter { todo in
        TodoRules.todoListDate(todo, timeZone: timeZone) >= oldestShown
      }
    } else {
      return todos
    }
  }
}
