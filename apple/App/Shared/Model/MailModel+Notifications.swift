import Foundation
import InboxCore

/// a thread a notification opens, and whether to start answering its notified message.
struct NotificationOpen: Equatable, Sendable {
  /// tells one request from another for the same thread.
  let id = UUID()
  /// the thread to open.
  var threadId: String
  /// whether the composer opens answering the thread.
  var answer = false
  /// the notified message the answer waits for; empty for none.
  var messageId = ""
}

extension MailModel {
  /// how long a notification's answer waits for the notified message to show in the thread.
  static let notificationAnswerWait: Duration = .seconds(5)

  /// refresh the mail for a push that came while the app is on screen.
  func refreshForPush() async {
    await reload()
  }

  /// how long an action from a notification waits for Firestore to take its snooze write, as
  /// Android's; offline, Firestore keeps it on the device and sends it later.
  static let notificationWriteWait: Duration = .seconds(3)

  /// the most threads the search for what a notified encrypted reply answers finds, as Android's.
  static let maxAnsweredSearchResults = 100

  /// the threads a notification's Done or Snooze covers, as Android's `notificationThreads`.
  ///
  /// that is its inbox row's (`inboxThreadsOf`) and, for an encrypted reply Gmail split off, the
  /// threads holding what it answers, found with the search the server's Done uses
  /// (`ThreadJoins.answeredSearch`), so they go even when not loaded. Offline, only the row.
  func notificationThreads(_ threadId: String) async -> [String] {
    if threads[threadId] == nil,
      let read = try? await backend.summaries(ids: [threadId], priority: .visible).first
    {
      threads[threadId] = read
    }
    let row = inboxThreadsOf(threadId)
    guard let query = threads[threadId].flatMap({ ThreadJoins.answeredSearch($0.answers) }),
      let found = try? await backend.threadIds(
        matching: query, limit: Self.maxAnsweredSearchResults)
    else { return row }
    var seen: Set<String> = []
    return (row + found.ids).filter { seen.insert($0).inserted }
  }

  /// how long a notification's Done waits to learn which threads besides the notified one its
  /// row covers.
  static let notificationThreadsWait: Duration = .seconds(3)

  /// done tapped on a notification, with no undo.
  ///
  /// the notified thread and the rest of its loaded row leave the inbox through the change queue
  /// first (kept on the device before anything is asked of Gmail), then what else its row covers
  /// (``notificationThreads(_:)``) when that is learned within ``notificationThreadsWait``, and
  /// their snoozes are dropped, here and in Firestore. A refusal comes later, through
  /// `onNotificationChangeRefused`.
  func doneFromNotification(_ threadId: String) async {
    let loadedRow = [threadId] + inboxThreadsOf(threadId).filter { $0 != threadId }
    for id in loadedRow {
      await queueFromNotification(id, add: [], remove: [SystemLabel.inbox])
    }
    let found = FoundThreads()
    let lookup = Task { found.ids = await notificationThreads(threadId) }
    let clock = ContinuousClock()
    let deadline = clock.now + Self.notificationThreadsWait
    while found.ids == nil && clock.now < deadline {
      try? await Task.sleep(for: .milliseconds(100))
    }
    lookup.cancel()
    let more = (found.ids ?? []).filter { !loadedRow.contains($0) }
    for id in more {
      await queueFromNotification(id, add: [], remove: [SystemLabel.inbox])
    }
    let covered = loadedRow + more
    await writeFromNotification { [backend] in
      for id in covered { try await backend.setSnooze(threadId: id, until: nil, watermark: nil) }
    }
    for id in covered {
      threads[id]?.labelIds.remove(SystemLabel.inbox)
      account.snoozes[id] = nil
      woken.remove(id)
      skippedInbox.remove(id)
    }
  }

  /// snooze tapped on a notification, with no undo and nothing learned.
  ///
  /// the thread's whole row (``notificationThreads(_:)``) is snoozed until `until`, each put back
  /// in the inbox through the change queue when it isn't there. Returns whether it went through:
  /// false when the notified thread can't be read.
  func snoozeFromNotification(_ threadId: String, until: Date) async -> Bool {
    let covered = await notificationThreads(threadId)
    let missing = covered.filter { threads[$0] == nil }
    if !missing.isEmpty,
      let read = try? await backend.summaries(ids: missing, priority: .visible)
    {
      for summary in read { threads[summary.id] = summary }
    }
    guard threads[threadId] != nil else { return false }
    let wallTime = LocalTime.toIso(until.epochMs)
    var watermarks: [String: String?] = [:]
    for id in covered {
      guard let summary = threads[id] else { continue }
      if !summary.inInbox {
        await queueFromNotification(id, add: [SystemLabel.inbox], remove: [])
      }
      account.snoozes[id] = ThreadSnoozeDoc(
        snoozeUntil: wallTime, snoozeWatermark: summary.historyId)
      woken.remove(id)
      skippedInbox.remove(id)
      watermarks[id] = summary.historyId
    }
    await writeFromNotification { [backend] in
      for (id, watermark) in watermarks {
        try await backend.setSnooze(threadId: id, until: wallTime, watermark: watermark)
      }
    }
    return true
  }

  /// done tapped on a todo's reminder, with no undo, as Android's `doneFromReminder`.
  ///
  /// the todo as shown, else as Firestore has it, is marked done (a repeating one making its next
  /// copy) and written, waited for a short while. One already done or deleted counts as gone
  /// through; returns false when the todo can't be read.
  func todoDoneFromNotification(_ id: String) async -> Bool {
    let current: Todo
    if todo(id) != nil {
      endTodoEdits([id])
      guard let shown = todo(id) else { return true }
      current = shown
    } else {
      guard let read = try? await backend.todo(id: id) else { return false }
      current = read
    }
    if current.deleted || current.state == .done { return true }
    let completion = TodoRules.withDone(current, now: Date().epochMs, newId: Self.newTodoId())
    let written = [completion.done] + (completion.spawned.map { [$0] } ?? [])
    for todo in written { showTodo(todo) }
    await writeFromNotification { [backend] in
      for todo in written { try await backend.saveTodo(todo) }
    }
    return true
  }

  // queues a notification's label change once the kept queue is read, and waits until it is
  // kept, so it is sent even if the app is closed next.
  private func queueFromNotification(_ threadId: String, add: [String], remove: [String]) async {
    await queueReady()
    await modify(threadId, add: add, remove: remove, fromNotification: true)?.value
  }

  /// the draft a notification's Reply opens in `threadId`: a draft already started there, else an
  /// answer to the thread's last message, once `messageId` shows in it or after
  /// `notificationAnswerWait`; Reply all when that message offers it, as the thread's buttons do.
  func notificationAnswer(threadId: String, messageId: String) async -> Draft? {
    if let started = sending.startedAnswer(inThread: threadId) { return started }
    let clock = ContinuousClock()
    let deadline = clock.now + Self.notificationAnswerWait
    var thread = try? await backend.thread(id: threadId)
    while !messageId.isEmpty, thread?.messages.contains(where: { $0.id == messageId }) != true,
      clock.now < deadline
    {
      try? await Task.sleep(for: .seconds(1))
      if let fresh = try? await backend.thread(id: threadId) { thread = fresh }
    }
    guard let last = thread?.messages.last(where: { !$0.isDraft }) else { return nil }
    let kind: ComposeKind =
      ComposeStart.offersReplyAll(last, ownAddresses: ownAddresses) ? .replyAll : .reply
    return answer(kind, to: last, threadId: threadId)
  }

  /// how long a snooze reminder waits to learn whether its answer is Reply all, as Android's.
  static let notificationReplyWait: Duration = .seconds(3)

  /// whether a snooze reminder about thread `threadId` answers with Reply all.
  ///
  /// as Android's `notificationReplyKind`: its newest message that isn't a draft reaches more than
  /// one other person, as the thread's buttons decide. False (Reply) when that can't be learned
  /// within ``notificationReplyWait``.
  func notificationOffersReplyAll(threadId: String) async -> Bool {
    guard let target = threads[threadId]?.gmailMessages.last(where: { !$0.draft })?.id else {
      return false
    }
    if let known = replyAllByMessage[target] { return known }
    let own = ownAddresses
    let ask = Task { [backend] () -> Bool? in
      guard
        let participants = try? await backend.messageRecipients(
          threadId: threadId, messageId: target)
      else { return nil }
      return Compose.offersReplyAll(participants, ownAddresses: own)
    }
    let timer = Task {
      try? await Task.sleep(for: Self.notificationReplyWait)
      ask.cancel()
    }
    let learned = await ask.value
    timer.cancel()
    if let learned { replyAllByMessage[target] = learned }
    return learned ?? false
  }

  // starts a Firestore write and waits for it a short while.
  private func writeFromNotification(_ write: @escaping @MainActor () async throws -> Void) async {
    let finished = WriteFinished()
    Task {
      try? await write()
      finished.done = true
    }
    let clock = ContinuousClock()
    let deadline = clock.now + Self.notificationWriteWait
    while !finished.done && clock.now < deadline {
      try? await Task.sleep(for: .milliseconds(100))
    }
  }
}

// the threads a notification's Done covers, once learned.
@MainActor
private final class FoundThreads {
  var ids: [String]?
}

// whether a write a notification's action started has finished.
@MainActor
private final class WriteFinished {
  var done = false
}
