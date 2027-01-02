import Foundation
import InboxCore
import Testing

@testable import Inbox

/// done all, Snooze all and undo on a bundle Gmail has more of, a new search, Done on a todo's
/// reminder, how long an undo stays on offer, tags with no label, and an encrypted reply Gmail
/// split off shown in the row of the thread it answers, a neighbor's saved copy for a swipe
/// between threads, a tagged todo in its label's bundle, an open bundle kept through Done and
/// undo, a scheduled reply shown as scheduled at once, Send & done and its undo, and Return
/// starting the next todo only while writing new ones, on the demo's mail.
@MainActor
@Suite struct MailModelTests {
  private static let promotions = "CATEGORY_PROMOTIONS"

  // a model on the demo's mail with the inbox and its bundles loaded.
  private func loaded() async throws -> (MailModel, DemoBackend) {
    let backend = DemoBackend()
    let model = MailModel(backend: backend)
    model.start()
    await model.reload()
    try #require(model.bundleHasMore(Self.promotions))
    return (model, backend)
  }

  // the first few of the Promotions bundle's threads, standing for those it loaded: the demo
  // loads every one.
  private func shown(_ model: MailModel) -> [String] {
    for section in model.sections(for: .inbox) {
      for item in section.items {
        if case .bundle(let label, let items) = item, label.id == Self.promotions {
          let ids = items.compactMap { item in
            if case .thread(let thread, _, _) = item { thread.id } else { nil }
          }
          return Array(ids.prefix(3))
        }
      }
    }
    return []
  }

  // a Promotions thread in Gmail's inbox past those `shown`.
  private func unloaded(_ backend: DemoBackend, shown: [String]) async throws -> String {
    let every = try await backend.threadStubs(
      labelIds: [SystemLabel.inbox, Self.promotions], limit: 500)
    return try #require(every.map(\.id).last { !shown.contains($0) })
  }

  private func choice(days: Int) -> TimeChoice {
    let date = Date().addingTimeInterval(Double(days) * 86_400)
    return TimeChoice(
      id: "test", label: "Later", symbol: "clock", date: date, learnAt: date, chosenAt: nil,
      source: .custom, keyId: nil)
  }

  // snoozes one thread, offering its own undo.
  private func snooze(_ model: MailModel, _ id: String) throws {
    try #require(model.snooze(.rows(threads: [id], todos: [], title: ""), to: choice(days: 2)))
    try #require(model.account.snoozes[id] != nil)
  }

  // whether `condition` holds within a second: the account's writes come back from the backend
  // after the model shows them, an older state first.
  private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<100 {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
  }

  @Test func undoingSnoozeAllPutsBackTheSweptThreadsSnoozes() async throws {
    let (model, backend) = try await loaded()
    let shown = shown(model)
    let other = try await unloaded(backend, shown: shown)
    try #require(
      model.snooze(
        .bundle(Self.promotions, threads: shown, todos: [], title: ""), to: choice(days: 1)))
    await model.sweep?.task.value
    #expect(await eventually { model.account.snoozes[other] != nil })
    let item = try #require(model.undo?.items.first { $0.id == other })
    #expect(item.snooze == nil)
    model.undoLast()
    #expect(await eventually { model.account.snoozes[other] == nil })
  }

  @Test(arguments: [false, true])
  func doneAllAndDeleteAllDropTheSweptThreadsSnoozes(delete: Bool) async throws {
    let (model, backend) = try await loaded()
    let shown = shown(model)
    let other = try await unloaded(backend, shown: shown)
    try snooze(model, other)
    if delete {
      model.deleteBundle(Self.promotions, threads: shown, todos: [])
    } else {
      model.doneBundle(Self.promotions, threads: shown, todos: [])
    }
    await model.sweep?.task.value
    #expect(await eventually { model.account.snoozes[other] == nil })
    model.undoLast()
    #expect(await eventually { model.account.snoozes[other] != nil })
  }

  @Test func undoStopsTheSweep() async throws {
    let (model, backend) = try await loaded()
    let shown = shown(model)
    let other = try await unloaded(backend, shown: shown)
    try snooze(model, other)
    model.doneBundle(Self.promotions, threads: shown, todos: [])
    let sweep = try #require(model.sweep)
    model.undoLast()
    await sweep.task.value
    #expect(await eventually { model.account.snoozes[other] != nil })
    #expect(model.undo == nil)
  }

  @Test func aSweepAfterNoUndoOffersItsOwn() async throws {
    let (model, backend) = try await loaded()
    let other = try await unloaded(backend, shown: shown(model))
    try snooze(model, other)
    let older = try #require(model.undo)
    model.doneBundle(Self.promotions, threads: [], todos: [])
    await model.sweep?.task.value
    let entry = try #require(model.undo)
    #expect(entry.id != older.id)
    #expect(entry.kind == .done)
    #expect(entry.items.contains { $0.id == other })
  }

  @Test func noTagIsUnlabeledBeforeTheLabelsLoad() async throws {
    let model = MailModel(backend: DemoBackend())
    var tagged = todo("tagged")
    tagged.text = "Pick up dry cleaning #errands"
    model.account.todos = [tagged]
    #expect(model.unlabeledTags.isEmpty)
    await model.reload()
    #expect(model.labelsLoaded)
    #expect(model.unlabeledTags.map(\.tag) == ["errands"])
  }

  @Test func aNewSearchStartsWithNoRows() async throws {
    let (model, _) = try await loaded()
    model.setSearchOpen(true)
    await model.search("lisbon")
    try #require(!model.searchThreadIds.isEmpty)
    let next = Task { await model.search("nothing matches this") }
    while model.searchQuery != "nothing matches this" { await Task.yield() }
    #expect(model.searchThreadIds.isEmpty)
    #expect(model.searching)
    await next.value
    #expect(!model.searching)
  }

  private func todo(_ id: String, every rule: TodoRepeat? = nil, done: Bool = false) -> Todo {
    let now = Date().epochMs
    return Todo(
      id: id,
      fields: TodoFields(
        text: "Water the plants", state: done ? .done : .active, createdAt: now, modifiedAt: now,
        snoozeUntil: nil, pinned: false, position: nil, deleted: false, repeat: rule,
        repeatSpawned: false, occurrence: nil))
  }

  @Test func doneOnATodosReminderMarksItDoneWithNoUndo() async throws {
    let (model, backend) = try await loaded()
    let daily = TodoRepeat(
      every: 1, unit: .day, weekday: 1, monthDay: 1, at: "09:00", anchor: "2026-01-01")
    model.saveTodo(todo("reminded", every: daily))
    let undoBefore = model.undo?.id
    #expect(await model.todoDoneFromNotification("reminded"))
    let stored = try #require(try await backend.todo(id: "reminded"))
    #expect(stored.state == .done)
    #expect(model.todo("reminded")?.state == .done)
    let next = try await backend.serverTodos().todos.filter {
      $0.id != "reminded" && $0.text == "Water the plants"
    }
    #expect(next.count == 1)
    #expect(next.first?.state == .active)
    #expect(model.undo?.id == undoBefore)
  }

  @Test func undoRunsOutOnItsOwn() async throws {
    let (model, _) = try await loaded()
    model.undoLifetime = .milliseconds(100)
    let id = try #require(model.inboxRows.first?.thread.summary.id)
    try snooze(model, id)
    #expect(model.undo != nil)
    #expect(await eventually { model.undo == nil })
  }

  @Test func aNewerUndoGetsItsWholeTime() async throws {
    let (model, _) = try await loaded()
    model.undoLifetime = .milliseconds(300)
    let ids = model.inboxRows.prefix(2).map(\.thread.summary.id)
    try #require(ids.count == 2)
    try snooze(model, ids[0])
    try await Task.sleep(for: .milliseconds(200))
    try snooze(model, ids[1])
    let newer = try #require(model.undo?.id)
    // past the older one's end: the newer one stays.
    try await Task.sleep(for: .milliseconds(150))
    #expect(model.undo?.id == newer)
    #expect(await eventually { model.undo == nil })
  }

  @Test func doneOnAReminderOfATodoDoneOrGone() async throws {
    let (model, _) = try await loaded()
    model.saveTodo(todo("finished", done: true))
    #expect(await model.todoDoneFromNotification("finished"))
    #expect(!(await model.todoDoneFromNotification("never-made")))
  }

  private static let lead = DemoPgp.threadId
  private static let split = DemoPgp.replyThreadId

  // the inbox's thread rows' ids, bundles' too.
  private func inboxThreadIds(_ model: MailModel) -> [String] {
    func ids(_ items: [ListItem]) -> [String] {
      items.flatMap { item -> [String] in
        switch item {
        case .thread(let thread, _, _): [thread.id]
        case .bundle(_, let bundled): ids(bundled)
        case .todo: []
        }
      }
    }
    return model.sections(for: .inbox).flatMap { ids($0.items) }
  }

  @Test func aSplitEncryptedReplyShowsInTheRowItAnswers() async throws {
    let (model, _) = try await loaded()
    let ids = inboxThreadIds(model)
    #expect(ids.contains(Self.lead))
    #expect(!ids.contains(Self.split))
    #expect(model.threadsOf(Self.lead) == [Self.lead, Self.split])
    #expect(model.rowKeyOf(Self.split) == Self.lead)
    let row = try #require(model.rowSummary(Self.lead))
    let lead = try #require(model.threads[Self.lead])
    let split = try #require(model.threads[Self.split])
    #expect(row.messageCount == lead.messageCount + split.messageCount)
    #expect(row.lastDate == split.lastDate)
    #expect(row.unread)
  }

  @Test func doneOnAJoinedRowReachesEveryThreadAndUndoBringsThemBack() async throws {
    let (model, _) = try await loaded()
    model.done(Self.lead)
    for id in [Self.lead, Self.split] {
      #expect(model.threads[id]?.inInbox == false)
    }
    #expect(!inboxThreadIds(model).contains(Self.lead))
    model.undoLast()
    for id in [Self.lead, Self.split] {
      #expect(model.threads[id]?.inInbox == true)
    }
    #expect(inboxThreadIds(model).contains(Self.lead))
  }

  @Test func snoozeOnAJoinedRowReachesEveryThreadAndUndoBringsThemBack() async throws {
    let (model, _) = try await loaded()
    try #require(model.snooze(.thread(Self.lead, title: ""), to: choice(days: 2)))
    for id in [Self.lead, Self.split] {
      #expect(model.account.snoozes[id] != nil)
    }
    #expect(!inboxThreadIds(model).contains(Self.lead))
    #expect(model.snoozedRows.map(\.thread.id).contains(Self.lead))
    #expect(model.rowSnooze(Self.lead).isSnoozed)
    model.undoLast()
    #expect(await eventually { model.account.snoozes[Self.split] == nil })
    #expect(await eventually { model.account.snoozes[Self.lead] == nil })
    #expect(inboxThreadIds(model).contains(Self.lead))
  }

  @Test func anOpenJoinedRowShowsEveryThreadsMessages() async throws {
    let (model, _) = try await loaded()
    let thread = try await model.openThread(Self.lead)
    #expect(thread.id == Self.lead)
    #expect(Set(thread.messages.map(\.threadId)) == [Self.lead, Self.split])
    #expect(thread.messages.map(\.date) == thread.messages.map(\.date).sorted())
  }

  @Test func doneFromANotificationReachesTheWholeRow() async throws {
    let (model, _) = try await loaded()
    await model.doneFromNotification(Self.split)
    for id in [Self.lead, Self.split] {
      #expect(model.threads[id]?.inInbox == false)
    }
  }

  /// a thread drawn beside the open one comes from its saved copy and stays unread.
  @Test func savedPreviewLeavesTheThreadUnread() async throws {
    let (model, _) = try await loaded()
    let id = try #require(
      model.threads.values.filter { $0.unread && $0.inInbox }.map(\.id).sorted().first)
    let preview = await model.savedPreview(id)
    #expect(preview?.id == id)
    #expect(preview?.messages.isEmpty == false)
    #expect(model.threads[id]?.unread == true)
  }

  // the items of the inbox's bundle for `labelId`, by row key; nil when it isn't a bundle.
  private func bundleKeys(_ model: MailModel, _ labelId: String) -> [String]? {
    for section in model.sections(for: .inbox) {
      for item in section.items {
        if case .bundle(let label, let items) = item, label.id == labelId {
          return items.map(\.id)
        }
      }
    }
    return nil
  }

  @Test func returnInANewTodoStartsTheNextAndInThatOneAnother() async throws {
    let (model, _) = try await loaded()
    model.account.settings.showTodos = true
    model.newTodo()
    let first = try #require(model.editingTodoId)
    model.editTodoText(first, "Buy milk")
    #expect(model.startsTodoAbove(first))
    #expect(model.newTodoAbove(first))
    let second = try #require(model.editingTodoId)
    #expect(second != first)
    model.editTodoText(second, "Buy eggs")
    #expect(model.startsTodoAbove(second))
    #expect(model.newTodoAbove(second))
    #expect(model.editingTodoId != second)
  }

  @Test func returnInAnExistingTodoOpenedToEditStartsNone() async throws {
    let (model, _) = try await loaded()
    model.account.settings.showTodos = true
    model.newTodo()
    let written = try #require(model.editingTodoId)
    model.editTodoText(written, "Buy milk")
    model.finishTodoEdit(written)
    let count = model.shownTodos.count
    model.startEditingTodo(written)
    #expect(!model.startsTodoAbove(written))
    #expect(!model.newTodoAbove(written))
    #expect(model.editingTodoId == written)
    #expect(model.shownTodos.count == count)
  }

  @Test func aTaggedTodoJoinsItsLabelsBundle() async throws {
    let (model, _) = try await loaded()
    model.account.settings.showTodos = true
    var tagged = todo("tagged")
    tagged.text = "Return the boots #purchases"
    model.account.todos.append(tagged)
    let keys = try #require(bundleKeys(model, "Label_purchases"))
    #expect(keys.contains(ListRowKey.todo("tagged")))
  }

  @Test func anOpenBundleStaysOpenThroughDoneAndUndo() async throws {
    let (model, _) = try await loaded()
    let social = "CATEGORY_SOCIAL"
    let before = try #require(bundleKeys(model, social))
    try #require(before.count == 2)
    model.list.send(.tap(key: ListRowKey.bundle(social)), supply: model.supply(for: .inbox))
    try #require(model.list.state.bundle?.labelId == social)
    model.done(try #require(before.first))
    model.list.supply(model.supply(for: .inbox))
    #expect(model.list.state.bundle?.labelId == social)
    #expect(bundleKeys(model, social)?.count == 1)
    model.undoLast()
    model.list.supply(model.supply(for: .inbox))
    #expect(model.list.state.bundle?.labelId == social)
    #expect(bundleKeys(model, social).map(Set.init) == Set(before))
  }

  // the thread's entries as its open screen orders them.
  private func entries(_ model: MailModel, _ thread: ThreadSummary) -> [ThreadEntry] {
    let rowThreads = Set(model.threadsOf(thread.id))
    return ThreadDrafts.threadEntries(
      thread.gmailMessages,
      local: model.sending.localDrafts.filter {
        ($0.threadId ?? $0.draftThreadId).map(rowThreads.contains) == true
      }.map(\.draft),
      outbox: model.sending.outboxDraftSet.messageIds)
  }

  private func scheduledCount(_ entries: [ThreadEntry]) -> Int {
    entries.filter { entry in if case .scheduled = entry { true } else { false } }.count
  }

  @Test func aScheduledReplyShowsAsScheduledBeforeItsSaveFinishes() async throws {
    let (model, _) = try await loaded()
    let summary = try #require(
      inboxThreadIds(model).compactMap { model.rowSummary($0) }.first {
        model.draftMark($0) == nil && model.threadsOf($0.id) == [$0.id]
      })
    let thread = try await model.openThread(summary.id)
    let last = try #require(thread.messages.last { !$0.isDraft })
    model.sending.answer(.reply, to: last, threadId: summary.id)
    let request = try #require(model.sending.composer)
    var draft = request.draft
    draft.body = "See you then"
    model.sending.send(
      request, draft: draft, edited: true, unencrypted: false,
      sendAt: Date().epochMs + 86_400_000, chosenAt: nil, undoable: false)
    #expect(model.sending.drafts.get(draft.localId)?.draft.messageId == nil)
    let row = try #require(model.rowSummary(summary.id))
    #expect(model.draftMark(row) == .scheduled)
    #expect(scheduledCount(entries(model, row)) == 1)
    #expect(entries(model, row).count == row.gmailMessages.count + 1)
    #expect(
      await eventually {
        model.sending.drafts.get(draft.localId)?.draft.outboxId != nil
          && model.sending.drafts.get(draft.localId)?.pendingSend == nil
      })
    let saved = try #require(model.rowSummary(summary.id))
    #expect(model.draftMark(saved) == .scheduled)
    #expect(scheduledCount(entries(model, saved)) == 1)
  }

  @Test func scheduleAndDoneMarksTheThreadDoneQuietlyAndUndoPutsItBack() async throws {
    let (model, _) = try await loaded()
    let summary = try #require(
      inboxThreadIds(model).compactMap { model.rowSummary($0) }.first {
        model.draftMark($0) == nil && model.threadsOf($0.id) == [$0.id]
      })
    let id = summary.id
    let thread = try await model.openThread(id)
    let last = try #require(thread.messages.last { !$0.isDraft })
    try snooze(model, id)
    let snoozed = model.account.snoozes[id]
    let undoBefore = model.undo?.id
    model.sending.answer(.reply, to: last, threadId: id)
    let request = try #require(model.sending.composer)
    var draft = request.draft
    draft.body = "Done here"
    model.sending.send(
      request, draft: draft, edited: true, unencrypted: false,
      sendAt: Date().epochMs + 86_400_000, chosenAt: nil, undoable: false, done: true)
    #expect(model.threads[id]?.inInbox == false)
    #expect(model.account.snoozes[id] == nil)
    #expect(model.undo?.id == undoBefore)
    let notice = try #require(model.sending.notice)
    #expect(notice.label(now: Date().epochMs).hasSuffix(", marked done"))
    guard case .scheduled(let outboxId, let localId, _, true) = notice else {
      Issue.record("not scheduled and marked done: \(notice)")
      return
    }
    model.sending.undoSend(outboxId: outboxId, localId: localId)
    #expect(model.threads[id]?.inInbox == true)
    #expect(await eventually { model.account.snoozes[id] == snoozed })
    #expect(model.sendDoneRoute?.threadId == id)
    #expect(model.sendDoneRoute?.open == true)
  }

  @Test func sendAndDoneOutsideTheInboxJustSends() async throws {
    let (model, _) = try await loaded()
    let summary = try #require(
      inboxThreadIds(model).compactMap { model.rowSummary($0) }.first {
        model.draftMark($0) == nil && model.threadsOf($0.id) == [$0.id]
      })
    let thread = try await model.openThread(summary.id)
    let last = try #require(thread.messages.last { !$0.isDraft })
    model.done(summary.id)
    model.sending.answer(.reply, to: last, threadId: summary.id)
    let request = try #require(model.sending.composer)
    model.sending.send(
      request, draft: request.draft, edited: true, unencrypted: false,
      sendAt: Date().epochMs + 86_400_000, chosenAt: nil, undoable: false, done: true)
    let notice = try #require(model.sending.notice)
    #expect(!notice.label(now: Date().epochMs).contains("marked done"))
  }
}
