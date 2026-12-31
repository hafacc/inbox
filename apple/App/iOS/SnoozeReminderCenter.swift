import BackgroundTasks
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import Foundation
import InboxCore
import UIKit
import UserNotifications

/// the snoozes a reminder check waits on: threads' and, while todos show, todos'.
private struct ReminderSnoozes {
  /// each snooze's end.
  var ends: [SnoozeEnd]
  /// each todo's text and pin, by its item id.
  var todos: [String: (text: String, pinned: Bool)]
}

/// notifies on the phone when a snooze ends, a thread's or a todo's, as Android's `SnoozeAlarm`
/// (docs/design.md "Notifications"): the server schedules nothing and only pings the phone when
/// a snooze change concerns it.
///
/// a check reads the account's snoozes ending no earlier than a day ago from Firestore, notifies
/// those that ended since the last check (not while the app is on screen, nor one newer mail
/// already woke, nor, with "Skip notifications for bundled mail" on, one that counts as bundled),
/// and records the earliest still ahead in `meta/snoozeWaits` so the server pings for a change
/// that moves it. iOS runs no code at a chosen time, so where Android sets one alarm and checks
/// again when it goes off, a check here also schedules a local notification at the wall time of
/// every snooze ahead (up to 48), judged as of the check, and asks for a background refresh at
/// the earliest. Checks run when the app comes on screen, on the server's ping, on that refresh,
/// on clock and time zone changes, when the app sees the snoozes change, and once the phone has
/// its push token after sign-in.
@MainActor
final class SnoozeReminderCenter {
  /// the app's one instance.
  static let shared = SnoozeReminderCenter()

  /// the `kind` in a reminder's data.
  static let kind = "snoozeEnded"
  /// the background refresh that checks again at the next snooze end.
  static let refreshTask = "cc.hafa.inbox.snoozeCheck"

  private static let checkedKey = "snoozeReminders.checkedAt"
  private static let checkedZoneKey = "snoozeReminders.checkedZone"
  private static let scheduledKey = "snoozeReminders.scheduled"
  private static let lapsedReadMs: Int64 = 24 * 60 * 60 * 1000
  private static let retryMs: Int64 = 15 * 60 * 1000
  private static let maxScheduled = 48
  private static let settleRounds = 3

  private weak var app: AppModel?
  private var running = false
  private var again = false
  private var pendingCheck: Task<Void, Never>?
  // bumped by `clear()`, so a check it overtook sets nothing more.
  private var generation = 0
  private var watching: [NSObjectProtocol] = []
  private let defaults = UserDefaults.standard

  /// follow `app`: check when it comes on screen and when the clock or time zone changes.
  func attach(_ app: AppModel) {
    self.app = app
    let center = NotificationCenter.default
    let names = [
      UIApplication.didBecomeActiveNotification,
      UIApplication.significantTimeChangeNotification,
      .NSSystemTimeZoneDidChange,
    ]
    watching = names.map { name in
      center.addObserver(forName: name, object: nil, queue: .main) { _ in
        Task { @MainActor in await SnoozeReminderCenter.shared.check() }
      }
    }
  }

  /// checks again a moment after the snoozes or todos of `model` change, and once at the start.
  func follow(_ model: MailModel) {
    PushDevices.shared.onSaved = { Task { await SnoozeReminderCenter.shared.check() } }
    Task { await check() }
    observe(model)
  }

  private func observe(_ model: MailModel) {
    withObservationTracking {
      _ = model.account.snoozes
      _ = model.account.todos
      _ = model.account.settings
    } onChange: { [weak self, weak model] in
      Task { @MainActor in
        guard let self, let model, self.app?.mail === model else { return }
        self.checkSoon()
        self.observe(model)
      }
    }
  }

  // one check after changes stop for a moment, so a burst of edits reads Firestore once.
  private func checkSoon() {
    pendingCheck?.cancel()
    pendingCheck = Task {
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      await check()
    }
  }

  /// register the background refresh, at launch.
  func registerRefresh() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTask, using: .main) {
      task in
      let finish = TaskFinish(task)
      let work = Task { @MainActor in
        await SnoozeReminderCenter.shared.check()
        finish.complete(true)
      }
      task.expirationHandler = {
        work.cancel()
        finish.complete(false)
      }
    }
  }

  private var model: MailModel? {
    if let model = app?.mail, model.backend is GoogleBackend {
      return model
    } else {
      return nil
    }
  }

  /// reads the pending snoozes, notifies what ended, schedules what is ahead and records the wait.
  ///
  /// "ended" means since the last check; the wait recorded is what this phone waits on. Does
  /// nothing while signed out or in the demo; a call while one runs makes it run once more after.
  func check() async {
    if running {
      again = true
      return
    }
    running = true
    defer { running = false }
    var rounds = 0
    repeat {
      again = false
      rounds += 1
      await checkOnce()
    } while again && rounds < Self.settleRounds
  }

  /// forget the last check and take back every reminder set, as sign-out does.
  func clear() {
    generation += 1
    again = false
    pendingCheck?.cancel()
    defaults.removeObject(forKey: Self.checkedKey)
    defaults.removeObject(forKey: Self.checkedZoneKey)
    defaults.removeObject(forKey: Self.scheduledKey)
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTask)
    let center = UNUserNotificationCenter.current()
    Task {
      let pending = await center.pendingNotificationRequests()
      center.removePendingNotificationRequests(
        withIdentifiers: pending.map(\.identifier).filter { SnoozeReminderIds.itemId($0) != nil })
    }
  }

  private var lastCheck: LastCheck? {
    guard let at = defaults.object(forKey: Self.checkedKey) as? Int64 else { return nil }
    let zone =
      defaults.string(forKey: Self.checkedZoneKey).flatMap { TimeZone(identifier: $0) } ?? .current
    return LastCheck(at: at, timeZone: zone)
  }

  // the reminders scheduled by the last check: each item's end.
  private var scheduled: [String: String] {
    get { defaults.dictionary(forKey: Self.scheduledKey) as? [String: String] ?? [:] }
    set { defaults.set(newValue, forKey: Self.scheduledKey) }
  }

  // runs only in a live session of a real account, and stops once `clear()` overtakes it.
  private func checkOnce() async {
    guard FirebaseApp.app() != nil, let model,
      let uid = (model.backend as? GoogleBackend)?.uid, Auth.auth().currentUser?.uid == uid
    else { return }
    let started = generation
    var live: Bool { generation == started && app?.mail === model }
    let zone = TimeZone.current
    let now = Date().epochMs
    let read = await readSnoozes(uid: uid, now: now, zone: zone)
    guard live else { return }
    guard let pending = read else { return scheduleRefresh(at: now + Self.retryMs) }
    let result = SnoozeReminders.checkSnoozes(
      pending.ends, since: lastCheck, now: now, timeZone: zone)
    let shownBySystem = scheduled
    let onScreen = UIApplication.shared.applicationState == .active
    let ended = result.ended.filter { !onScreen && shownBySystem[$0.itemId] != $0.until }
    let ahead = pending.ends.filter { $0.endsAt(zone) > now }
      .sorted { $0.endsAt(zone) < $1.endsAt(zone) }
      .prefix(Self.maxScheduled)
    let replyAll = await repliesAll(model, Set((ended + ahead).map(\.itemId)))
    guard live else { return }
    defaults.set(now, forKey: Self.checkedKey)
    defaults.set(zone.identifier, forKey: Self.checkedZoneKey)
    let center = UNUserNotificationCenter.current()
    var added: [String] = []
    // what this check set goes again when `clear()` came while it ran.
    func abandon() {
      center.removePendingNotificationRequests(withIdentifiers: added)
      center.removeDeliveredNotifications(withIdentifiers: added)
    }
    for end in ended {
      guard live else { return abandon() }
      guard let content = content(for: end, pending: pending, replyAll: replyAll) else {
        continue
      }
      try? await center.add(
        UNNotificationRequest(
          identifier: SnoozeReminderIds.request(end.itemId), content: content, trigger: nil))
      added.append(SnoozeReminderIds.request(end.itemId))
    }
    var planned: [String: String] = [:]
    for end in ahead {
      guard live else { return abandon() }
      guard let content = content(for: end, pending: pending, replyAll: replyAll),
        let trigger = trigger(end.until)
      else { continue }
      planned[end.itemId] = end.until
      try? await center.add(
        UNNotificationRequest(
          identifier: SnoozeReminderIds.request(end.itemId), content: content, trigger: trigger))
      added.append(SnoozeReminderIds.request(end.itemId))
    }
    let requests = await center.pendingNotificationRequests()
    guard live else { return abandon() }
    let stale = requests.map(\.identifier).filter { id in
      SnoozeReminderIds.itemId(id).map { planned[$0] == nil } ?? false
    }
    center.removePendingNotificationRequests(withIdentifiers: stale)
    scheduled = planned
    scheduleRefresh(at: result.next?.endsAt(zone))
    if PushDevices.shared.hasSavedToken(uid: uid) {
      await recordWait(
        uid: uid, next: result.next, scheduledThrough: planned.values.max(), zone: zone)
    }
  }

  // the threads among `itemIds` whose reminder answers with Reply all, learned side by side so
  // many ending at once wait as long as one.
  private func repliesAll(_ model: MailModel, _ itemIds: Set<String>) async -> Set<String> {
    let asks = itemIds.filter { SnoozeReminders.todoId(of: $0) == nil }.map { id in
      (id, Task { await model.notificationOffersReplyAll(threadId: id) })
    }
    var found: Set<String> = []
    for (id, ask) in asks where await ask.value {
      found.insert(id)
    }
    return found
  }

  // a notification at the snooze's wall time in whatever zone the phone is in then.
  private func trigger(_ until: String) -> UNCalendarNotificationTrigger? {
    let parts = until.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
    guard parts.count == 6 else { return nil }
    let components = DateComponents(
      year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4],
      second: parts[5])
    return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
  }

  // what a snooze's end shows, or nil when it notifies nothing: a thread newer mail woke, or a
  // thread or todo that counts as bundled while "Skip notifications for bundled mail" is on.
  private func content(for end: SnoozeEnd, pending: ReminderSnoozes, replyAll: Set<String>)
    -> UNMutableNotificationContent?
  {
    let model = model
    let content = UNMutableNotificationContent()
    content.sound = .default
    content.threadIdentifier = NotificationKinds.reminderGroup
    if let todoId = SnoozeReminders.todoId(of: end.itemId) {
      let todo = pending.todos[end.itemId]
      if quiet(labelIds: [], tagText: todo?.text, pinned: todo?.pinned ?? false) { return nil }
      let shown = SnoozeReminders.todoEndedContent(text: todo?.text ?? "")
      content.title = shown.title
      content.body = shown.body
      content.categoryIdentifier = NotificationKinds.todo
      content.userInfo = ["kind": Self.kind, "todoId": todoId, "account": model?.email ?? ""]
    } else {
      if model?.woken.contains(end.itemId) == true { return nil }
      let thread = model?.threads[end.itemId]
      let tagged = model?.emailTodo(end.itemId)?.text
      if let thread, quiet(labelIds: thread.labelIds, tagText: tagged, pinned: thread.isPinned) {
        return nil
      }
      let sender = thread?.senders.last
      let shown = SnoozeReminders.threadEndedContent(
        subject: thread?.subject, encrypted: thread?.encrypted ?? false,
        sender: sender.map { $0.name.isEmpty ? $0.email : $0.name })
      content.title = shown.title
      content.body = shown.body
      content.categoryIdentifier =
        replyAll.contains(end.itemId)
        ? NotificationKinds.threadReminderReplyAll : NotificationKinds.threadReminder
      content.userInfo = ["kind": Self.kind, "threadId": end.itemId, "account": model?.email ?? ""]
    }
    return content
  }

  // `ArrivalBundles.bundledOnWake` over a thread's labels and, while todos show, the labels its
  // todo's tags name; never quiet when the setting is off or the labels aren't loaded.
  private func quiet(labelIds: Set<String>, tagText: String?, pinned: Bool) -> Bool {
    guard let model, model.account.settings.quietBundles, !model.labels.isEmpty else {
      return false
    }
    var labels = Array(labelIds)
    if model.account.settings.showTodos, let tagText {
      labels += TagIndex.todoLabelIds(tagText, index: model.labelTags)
    }
    return ArrivalBundles.bundledOnWake(
      labels, pinned: pinned, bundleLabelIds: model.bundleLabelIds)
  }

  // the threads and, while todos show, the live todos not done whose snooze ends no earlier than
  // a day before now, read from Firestore (from its cache when offline); nil when they can't be.
  private func readSnoozes(uid: String, now: Int64, zone: TimeZone) async -> ReminderSnoozes? {
    let from = LocalTime.toIso(now - Self.lapsedReadMs, timeZone: zone)
    do {
      let threads = try await liveUser(uid).collection("threads")
        .whereField("snoozeUntil", isGreaterThanOrEqualTo: from).getDocuments()
      var ends = threads.documents.compactMap { document -> SnoozeEnd? in
        guard let until = document.data()["snoozeUntil"] as? String, LocalTime.isLocalIso(until)
        else { return nil }
        return SnoozeEnd(itemId: document.documentID, until: until)
      }
      let settings = try await liveUser(uid).getDocument().data()?["settings"] as? [String: Any]
      var todos: [String: (text: String, pinned: Bool)] = [:]
      if settings?["showTodos"] as? Bool != false {
        let found = try await liveUser(uid).collection("todos")
          .whereField("deleted", isEqualTo: false)
          .whereField("state", isEqualTo: "ACTIVE")
          .whereField("snoozeUntil", isGreaterThanOrEqualTo: from).getDocuments()
        for document in found.documents {
          let todo = TodoRules.readTodo(
            id: document.documentID, data: FirestoreValues.fields(document.data()), now: now)
          // a todo on an email has no snooze of its own, so no reminder.
          guard let end = SnoozeReminders.todoSnoozeEnd(todo) else { continue }
          ends.append(end)
          todos[end.itemId] = (todo.text, todo.pinned)
        }
      }
      return ReminderSnoozes(ends: ends, todos: todos)
    } catch {
      return nil
    }
  }

  // the account's document, from the Firestore instance as it is now, while `uid`'s session is
  // live: sign-out terminates the instance, and a call on a terminated one raises an exception.
  private func liveUser(_ uid: String) throws -> DocumentReference {
    guard let backend = model?.backend as? GoogleBackend, backend.uid == uid, backend.live else {
      throw CancellationError()
    }
    return Firestore.firestore().collection("users").document(uid)
  }

  // records the snooze waited on, then reads again: the server skips pinging for a snooze written
  // before the record's time, so one written between the first read and the record must be seen
  // here. When what to wait on changed, the check runs again (up to `settleRounds` in all).
  private func recordWait(
    uid: String, next: SnoozeEnd?, scheduledThrough: String?, zone: TimeZone
  ) async {
    let now = Date().epochMs
    guard
      await PushDevices.shared.setSnoozeWait(
        uid: uid, wait: next, scheduledThrough: scheduledThrough)
    else {
      return scheduleRefresh(at: now + Self.retryMs)
    }
    guard let again = await readSnoozes(uid: uid, now: now, zone: zone) else {
      return scheduleRefresh(at: now + Self.retryMs)
    }
    let latest = SnoozeReminders.checkSnoozes(again.ends, since: nil, now: now, timeZone: zone)
      .next
    if latest != next { self.again = true }
  }

  // asks iOS to run a check at `at` (epoch ms) or soon after; none when nil.
  private func scheduleRefresh(at: Int64?) {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTask)
    guard let at else { return }
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
    request.earliestBeginDate = Date(epochMs: at)
    try? BGTaskScheduler.shared.submit(request)
  }
}
