import Foundation
import InboxCore

/// the rows that join an encrypted reply Gmail split off to the thread it answers (`RowJoins`),
/// as Android's `MailModel`: a joined row goes by its lead's id, and every action on it reaches
/// each of its threads.
extension MailModel {
  /// the ids of the inbox's own lists: Gmail's INBOX, each bundle's and in focus mode its pinned
  /// list, plus threads whose snooze ended lately (they sort by that end, so may be past the pages
  /// loaded).
  var inboxIds: [String] {
    let nowMs = now.epochMs
    let lapsed = account.snoozes.filter { _, doc in
      Wake.recentlyLapsed(doc.snoozeDoc().snoozeUntil, now: nowMs)
    }.keys.sorted()
    let bundled = bundleIds.keys.sorted().flatMap { bundleIds[$0] ?? [] }
    var seen: Set<String> = []
    return ((lists[.inbox] ?? []) + bundled + (focusOn ? focusIds : []) + lapsed).filter {
      seen.insert($0).inserted
    }
  }

  /// the inbox's joined rows, its snoozed threads among them as they stay in Gmail's INBOX;
  /// Snoozed shares them, so a reply split off a snoozed thread wakes it in both.
  var inboxGroups: [String: [String]] {
    let snoozed = account.snoozes.keys.sorted()
    var seen: Set<String> = []
    let ids = (inboxIds + snoozed).filter { id in
      seen.insert(id).inserted && threads[id]?.inInbox == true
    }
    return RowJoins.groups(ids, threads: threads)
  }

  /// the threads of each row `view` joins from several, keyed by each thread's id.
  ///
  /// each list holds the row's threads, its lead (whose id is the row's) first. Threads with a row
  /// of their own are left out.
  func joinedThreads(for view: MailView) -> [String: [String]] {
    switch view {
    case .inbox, .snoozed: inboxGroups
    case .todos, .outbox: [:]
    case .search: RowJoins.groups(searchThreadIds, threads: threads)
    default: RowJoins.groups(lists[view] ?? [], threads: threads)
    }
  }

  /// the list in use: the search while it is open, else the view.
  var shownView: MailView { searchOpen ? .search(searchQuery) : view }

  /// the Gmail threads of the row `id` names in the list in use (or that `id` is joined into):
  /// one, or each of a joined row's, lead first.
  func threadsOf(_ id: String) -> [String] {
    joinedThreads(for: shownView)[id] ?? [id]
  }

  /// the Gmail threads of these rows, each once (see ``threadsOf(_:)-swift.method``).
  func threadsOf(_ ids: [String]) -> [String] {
    let groups = joinedThreads(for: shownView)
    var seen: Set<String> = []
    return ids.flatMap { groups[$0] ?? [$0] }.filter { seen.insert($0).inserted }
  }

  /// the Gmail threads of the inbox row `id` shows in, whatever list shows: one, or each of a
  /// joined row's.
  func inboxThreadsOf(_ id: String) -> [String] {
    inboxGroups[id] ?? [id]
  }

  /// the key of the row a thread shows in: its own, or its joined row's lead's.
  func rowKeyOf(_ id: String) -> String {
    joinedThreads(for: shownView)[id]?.first ?? id
  }

  /// what the row `id` shows: a joined row's summary (`RowJoins.summary`), or the thread's own.
  func rowSummary(_ id: String) -> ThreadSummary? {
    let group = threadsOf(id)
    guard group.count > 1 else { return threads[id] }
    let members = group.compactMap { threads[$0] }
    return members.count == group.count ? RowJoins.summary(members) : threads[id]
  }

  /// the snooze of the row `id` as its row and screen show it: a joined row's from all its
  /// threads (`RowJoins.snooze`), else the thread's own.
  func rowSnooze(_ id: String) -> RowSnooze {
    let group = threadsOf(id)
    guard group.count > 1,
      let row = ListLayout.joinedRow(
        group, threads: threads, snoozes: account.snoozes, woken: woken, now: now)
    else { return snoozeState(id) }
    return RowSnooze.row(row.status, until: row.snoozeUntil)
  }

  /// the email todo the row `id` shows: that of the first of its threads that has one.
  func rowEmailTodo(_ id: String) -> EmailTodo? {
    LinkedTodos.rowEmailTodo(shownEmailTodos, threadIds: threadsOf(id))
  }
}
