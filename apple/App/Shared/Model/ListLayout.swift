import Foundation
import InboxCore

/// one row of a list: a thread, a todo, or a bundle of an inbox label's threads and todos.
enum ListItem: Identifiable, Hashable, Sendable {
  /// a thread, with its snooze and its email's todo.
  case thread(ThreadSummary, status: RowSnooze, todo: EmailTodo?)
  /// a todo of its own, with its snooze.
  case todo(Todo, status: RowSnooze)
  /// a label's threads and todos folded into one row.
  case bundle(MailLabel, items: [ListItem])

  /// the row's key, unique in its list.
  var id: String {
    switch self {
    case .thread(let thread, _, _): ListRowKey.thread(thread.id)
    case .todo(let todo, _): ListRowKey.todo(todo.id)
    case .bundle(let label, _): ListRowKey.bundle(label.id)
    }
  }
}

/// a list section as the screen shows it: its heading, rows, and whether it offers "Done all".
struct MailSection: Identifiable, Hashable {
  /// key of the heading.
  var id: String
  /// heading text.
  var title: String
  /// rows, in order.
  var items: [ListItem]
  /// whether the heading offers "Done all".
  var canDoneAll = false
}

/// the rows InboxCore's list model lays out, and its sections as the screen shows them.
enum ListLayout {
  /// threads as list rows at `now`, with their snoozes and the threads newer mail woke; Sent's
  /// (`sent`) dated by the user's own newest message.
  static func rows(
    _ summaries: [ThreadSummary], snoozes: [String: ThreadSnoozeDoc], woken: Set<String>,
    now: Date, sent: Bool = false
  ) -> [ListModelRow<ListedThread>] {
    summaries.map { summary in
      var dated = summary
      if sent { dated.lastDate = summary.sentDate }
      let doc = snoozes[summary.id]?.snoozeDoc()
      let status = ThreadSnooze.snoozeStatus(
        doc, now: now.epochMs, hasNewerMessage: woken.contains(summary.id))
      return ListModelRow(
        thread: ListedThread(summary: dated), status: status, snoozeUntil: doc?.snoozeUntil,
        sortDate: ThreadSnooze.inboxSortDate(dated.lastDate.epochMs, doc, status))
    }
  }

  /// a joined row (`RowJoins`) at `now`; nil when a member has no summary.
  ///
  /// the threads of `members`, lead first, become one row with their joined snooze; Sent's (`sent`)
  /// is dated by the user's own newest message.
  static func joinedRow(
    _ members: [String], threads: [String: ThreadSummary], snoozes: [String: ThreadSnoozeDoc],
    woken: Set<String>, now: Date, sent: Bool = false
  ) -> ListModelRow<ListedThread>? {
    let summaries = members.compactMap { threads[$0] }
    guard summaries.count == members.count, !summaries.isEmpty else { return nil }
    var joined = RowJoins.summary(summaries)
    if sent { joined.lastDate = joined.sentDate }
    let snooze = RowJoins.snooze(summaries, snoozes: snoozes, woken: woken, now: now)
    let doc = snooze.snoozeUntil.map { SnoozeDoc(snoozeUntil: $0, snoozeWatermark: nil) }
    return ListModelRow(
      thread: ListedThread(summary: joined), status: snooze.status,
      snoozeUntil: snooze.snoozeUntil,
      sortDate: ThreadSnooze.inboxSortDate(joined.lastDate.epochMs, doc, snooze.status),
      members: members)
  }

  /// one row as the screen shows it.
  static func item(
    _ row: ListModelRow<ListedThread>, emailTodos: [String: EmailTodo]
  ) -> ListItem {
    .thread(
      row.thread.summary, status: RowSnooze.row(row.status, until: row.snoozeUntil),
      todo: ListModel.rowTodo(emailTodos, row))
  }

  /// a todo of its own as the screen shows it at `now`.
  static func item(_ todo: Todo, now: Date) -> ListItem {
    .todo(todo, status: RowSnooze.todo(todo, now: now))
  }

  /// the list model's sections as the screen shows them; a group whose label is unknown shows
  /// its rows loose.
  static func sections(
    _ models: [ListSectionModel<ListedThread>], labels: [MailLabel],
    emailTodos: [String: EmailTodo], now: Date
  ) -> [MailSection] {
    models.map { model in
      MailSection(
        id: model.key, title: model.title,
        items: model.entries.flatMap { entry -> [ListItem] in
          switch entry {
          case .thread(let row):
            return [item(row, emailTodos: emailTodos)]
          case .todo(let todo):
            return [item(todo, now: now)]
          case .group(let group):
            let items = group.items.map { groupItem in
              switch groupItem {
              case .thread(let row): item(row, emailTodos: emailTodos)
              case .todo(let todo): item(todo, now: now)
              }
            }
            if let label = labels.first(where: { $0.id == group.labelId }) {
              return [.bundle(label, items: items)]
            } else {
              return items
            }
          }
        }, canDoneAll: model.canDoneAll)
    }
  }

  /// the Todos view's headings as the screen shows them.
  static func sections(
    _ buckets: [TodosViewBucket<ListModelRow<ListedThread>>], now: Date
  ) -> [MailSection] {
    buckets.map { bucket in
      MailSection(
        id: "todos:\(bucket.label)", title: bucket.label,
        items: bucket.entries.map { entry in
          switch entry {
          case .todo(let todo): item(todo, now: now)
          case .email(let row, let todo):
            .thread(
              row.thread.summary, status: RowSnooze.row(row.status, until: row.snoozeUntil),
              todo: todo)
          }
        })
    }
  }
}
