import Foundation
import Testing

@testable import InboxCore

/// a thread summary as the list model tests give it.
struct ListModelTestThread: ListThread, Hashable {
  let id: String
  let labelIds: [String]
}

typealias ListModelTestRow = ListModelRow<ListModelTestThread>
typealias ListModelTestSection = ListSectionModel<ListModelTestThread>
typealias ListModelTestState = ListState<ListModelTestRow, Todo>

/// the list model specs' now: 2026-11-02 11:50 in New York.
let listModelNow = LocalTime.toEpoch("2026-11-02T11:50:00", timeZone: newYork)!
let listModelHour: Int64 = 60 * 60 * 1000

/// a row of thread `id`, `hoursAgo` hours before `listModelNow`.
func listModelRow(_ id: String, _ hoursAgo: Int64, _ labelIds: [String] = ["INBOX"])
  -> ListModelTestRow
{
  ListModelRow(
    thread: ListModelTestThread(id: id, labelIds: labelIds), status: .none, snoozeUntil: nil,
    sortDate: listModelNow - hoursAgo * listModelHour)
}

/// no bundle has more to load.
func listModelNoMore(_ labelId: String) -> ListBundlePaging {
  ListBundlePaging(more: false, loading: false)
}

/// the list state after laying out `sections` and then `events`, checked against every rule.
func listModelState(
  _ sections: [ListModelTestSection], _ events: ListEvent<ListModelTestRow, Todo>...
) -> ListModelTestState {
  var state = ListModelTestState().step(
    .layout(ListModel.layoutSections(sections, paging: listModelNoMore)))
  for event in events { state = state.step(event) }
  #expect(state.problems == [])
  return state
}

/// a section's entries: thread ids, todo row keys and group labels.
func listModelEntryIds(_ section: ListModelTestSection) -> [String] {
  section.entries.map { entry in
    switch entry {
    case .thread(let row): row.thread.id
    case .todo(let todo): ListRowKey.todo(todo.id)
    case .group(let group): group.labelId
    }
  }
}

/// email todos on `threadIds`.
func listModelEmailTodos(_ threadIds: [String]) -> [String: EmailTodo] {
  LinkedTodos.emailTodosByThread(
    threadIds.map { threadId in
      LinkedTodos.newEmailTodo(threadId: threadId, text: "on \(threadId)", now: listModelNow)
    })
}

/// a section as fixtures give it: its key and its entries' names.
struct ListModelSectionShape: Hashable, Decodable {
  let key: String
  let entries: [String]
}

/// the shape fixtures give a list: each section's key and entries.
func listModelShape(
  _ sections: [ListModelTestSection], byThread: [String: EmailTodo] = [:]
) -> [ListModelSectionShape] {
  func threadShape(_ row: ListModelTestRow) -> String {
    ListModel.rowTodo(byThread, row) == nil ? row.thread.id : "\(row.thread.id)+todo"
  }
  return sections.map { section in
    let entries = section.entries.map { entry -> String in
      switch entry {
      case .thread(let row):
        return threadShape(row)
      case .todo(let todo):
        return "todo:\(todo.id)"
      case .group(let group):
        let items = group.items.map { item in
          switch item {
          case .thread(let row): threadShape(row)
          case .todo(let todo): "todo:\(todo.id)"
          }
        }
        return "\(group.labelId)[\(items.joined(separator: ","))]"
      }
    }
    return ListModelSectionShape(key: section.key, entries: entries)
  }
}
