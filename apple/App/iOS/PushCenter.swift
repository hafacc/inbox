import FirebaseCore
import FirebaseMessaging
import InboxCore
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// what a push or a notification's `userInfo` says, as `functions/src/lib/notification.ts` sends
/// it: the data keys sit beside `aps`.
struct PushData: Sendable {
  /// `message`, `clear` or `snooze`.
  var kind: String
  /// the thread it is about.
  var threadId: String
  /// the notified message.
  var messageId: String
  /// the account it is for.
  var account: String
  /// lets Done run on the server without a sign-in; empty when none.
  var actionToken: String
  /// what a `clear` push asks for; nil for any other.
  var clear: ClearPush?
  /// the todo a snooze reminder is about; empty for none.
  var todoId: String
  /// when the notified message came, epoch milliseconds as text; empty when unknown.
  var sentAt: String
  /// the sign-in code Copy copies; empty for none.
  var signInCode: String

  /// the data in `userInfo`.
  init(_ userInfo: [AnyHashable: Any]) {
    func field(_ key: String) -> String { userInfo[key] as? String ?? "" }
    kind = field("kind")
    threadId = field("threadId")
    messageId = field("messageId")
    account = field("account")
    actionToken = field("actionToken")
    todoId = field("todoId")
    sentAt = field("sentAt")
    signInCode = field("signInCode")
    var data: [String: String] = [:]
    for (key, value) in userInfo {
      if let key = key as? String, let value = value as? String { data[key] = value }
    }
    clear = NotificationRules.parseClear(data)
  }
}

/// the phone's notifications, as Android's `PushService`, `Notifier` and `NotificationActions`:
/// FCM's token, the permission, the `message` category's Done, Snooze and Reply (and Copy for a
/// sign-in code), what a tap or an action does, and pushes that come while the app is on screen
/// (a refresh instead of a banner).
@MainActor
final class PushCenter: NSObject {
  /// the app's one instance.
  static let shared = PushCenter()

  private static let doneAction = NotificationKinds.doneAction
  private static let snoozeAction = NotificationKinds.snoozeAction
  private static let replyAction = NotificationKinds.replyAction
  private static let copyAction = NotificationKinds.copyAction
  // the time the registered Snooze button names, epoch milliseconds.
  private static let snoozeAtKey = "push.snoozeAt"
  // how long an action started with the app closed waits for the account's mail to load.
  private static let modelWait: Duration = .seconds(5)
  // how long an action waits for its change to reach Gmail before it lets the app be suspended.
  private static let sendWait: Duration = .seconds(10)

  private weak var app: AppModel?

  /// follows the sessions of `app`: each one asks for permission and keeps the buttons current.
  func attach(_ app: AppModel) {
    self.app = app
    app.onSessionStart = { [weak self] model in self?.sessionStarted(model) }
    app.onSessionEnd = { [weak self] in self?.sessionEnded() }
    if let model = app.mail { sessionStarted(model) }
    registerCategories()
    SnoozeReminderCenter.shared.attach(app)
  }

  /// become the notification center's and FCM's delegate, at launch.
  func configure() {
    UNUserNotificationCenter.current().delegate = self
    if FirebaseApp.app() != nil { Messaging.messaging().delegate = self }
  }

  private func sessionStarted(_ model: MailModel) {
    registerCategories()
    model.onNotificationChangeRefused = { [weak self, weak model] threadId in
      guard let self, let model else { return }
      Task {
        await self.notifyFailed(
          "Couldn't mark as done", PushData(["threadId": threadId, "account": model.email]))
      }
    }
    // notifications about threads read, done, snoozed or opened here go, and after each reload
    // those that no longer apply.
    model.onClearNotifications = { [weak self] ids in
      Task { await self?.removeDelivered(threadIds: Set(ids)) }
    }
    model.onReloaded = { [weak self, weak model] in
      guard let self, let model else { return }
      Task { await self.clearStale(model) }
    }
    followStats(model)
    guard model.backend is GoogleBackend else { return }
    followSenders(model)
    SnoozeReminderCenter.shared.follow(model)
    ChangeFlush.shared.follow(model)
  }

  // keeps the account's own addresses where the notification extension reads them, so it can
  // tell Reply from Reply all.
  private func followSenders(_ model: MailModel) {
    let addresses = withObservationTracking {
      model.ownAddresses
    } onChange: { [weak self, weak model] in
      Task { @MainActor in
        guard let self, let model, self.app?.mail === model else { return }
        self.followSenders(model)
      }
    }
    if let uid = (model.backend as? GoogleBackend)?.uid {
      OwnAddresses.save(addresses, uid: uid)
    }
  }

  // takes away the new-mail notifications `mailNotificationStale` says no longer apply: their
  // thread was read, taken out of the inbox or snoozed. Reminders and notes about actions stay.
  // New mail for another account, which iOS showed anyway, goes too.
  private func clearStale(_ model: MailModel) async {
    let center = UNUserNotificationCenter.current()
    let gone = await center.deliveredNotifications().filter { notification in
      let push = PushData(notification.request.content.userInfo)
      let arrived = Int64(push.sentAt).map { Date(epochMs: $0) } ?? notification.date
      return push.kind == "message"
        && (!Push.isForAccount(push.account, signedInEmail: model.email)
          || (!push.threadId.isEmpty && model.notificationStale(push.threadId, arrivedAt: arrived)))
    }
    center.removeDeliveredNotifications(withIdentifiers: gone.map(\.request.identifier))
  }

  private func sessionEnded() {
    let center = UNUserNotificationCenter.current()
    center.removeAllDeliveredNotifications()
    SnoozeReminderCenter.shared.clear()
    registerCategories()
  }

  // registers again whenever the learned snooze times change, as they move the Snooze button.
  private func followStats(_ model: MailModel) {
    withObservationTracking {
      _ = model.account.snoozeStats
    } onChange: { [weak self, weak model] in
      Task { @MainActor in
        guard let self, let model, self.app?.mail === model else { return }
        self.registerCategories()
        self.followStats(model)
      }
    }
  }

  /// register the notification categories and their buttons.
  ///
  /// new mail gets Done (unless the push has no action token), Snooze until the time the snooze
  /// sheet shows first (`NotificationRules.notificationSnoozeTime`) and Reply or Reply all; the
  /// server's category for mail with a sign-in code gets Copy code, Done and Reply; the todo
  /// reminder gets Done. the per-code categories the notification extension added are kept. iOS
  /// fixes a button's title per category, so this runs again as the app comes and goes and as the
  /// learned times change.
  func registerCategories() {
    let now = Date().epochMs
    var snoozeAt: Int64
    if let model = app?.mail, model.account.profileLoaded {
      snoozeAt = NotificationRules.notificationSnoozeTime(
        stats: model.account.snoozeStats, now: now)
    } else if let named = UserDefaults.standard.object(forKey: Self.snoozeAtKey) as? Int64,
      named > now
    {
      // until the account's learned times load, the time named before stands while still ahead.
      snoozeAt = named
    } else {
      snoozeAt = NotificationRules.notificationSnoozeTime(
        stats: SnoozeStatsWire.sharedFromWire(nil), now: now)
    }
    UserDefaults.standard.set(snoozeAt, forKey: Self.snoozeAtKey)
    let snoozeTitle = NotificationRules.snoozeActionLabel(snoozeAt, now: now)
    Task { await NotificationKinds.register(Self.categories(snoozeTitle: snoozeTitle)) }
  }

  // the app's own categories, with Snooze named `snoozeTitle`.
  private nonisolated static func categories(snoozeTitle: String) -> Set<UNNotificationCategory> {
    let done = NotificationKinds.done
    let snooze = UNNotificationAction(
      identifier: NotificationKinds.snoozeAction,
      title: snoozeTitle, options: [],
      icon: UNNotificationActionIcon(systemImageName: "clock"))
    func category(_ identifier: String, _ actions: [UNNotificationAction], summary: String)
      -> UNNotificationCategory
    {
      UNNotificationCategory(
        identifier: identifier, actions: actions, intentIdentifiers: [],
        hiddenPreviewsBodyPlaceholder: nil, categorySummaryFormat: summary, options: [])
    }
    var categories: Set<UNNotificationCategory> = [
      category(
        NotificationKinds.threadReminder, [done, snooze, NotificationKinds.reply(replyAll: false)],
        summary: NotificationKinds.reminderSummary),
      category(
        NotificationKinds.threadReminderReplyAll,
        [done, snooze, NotificationKinds.reply(replyAll: true)],
        summary: NotificationKinds.reminderSummary),
      category(NotificationKinds.todo, [done], summary: NotificationKinds.reminderSummary),
      NotificationKinds.codeCategory(
        NotificationKinds.messageCode, copyTitle: "Copy code", canDone: true, replyAll: false),
      NotificationKinds.codeCategory(
        NotificationKinds.messageCodeNoDone, copyTitle: "Copy code", canDone: false,
        replyAll: false),
    ]
    for canDone in [true, false] {
      for replyAll in [false, true] {
        let actions =
          (canDone ? [done] : []) + [snooze, NotificationKinds.reply(replyAll: replyAll)]
        categories.insert(
          category(
            NotificationKinds.message(canDone: canDone, replyAll: replyAll), actions,
            summary: NotificationKinds.mailSummary))
      }
    }
    return categories
  }

  /// a push the app got itself (FCM's data, or an alert's data with the app running): new mail
  /// refreshes while the app is on screen, and a `clear` push (mail read or archived elsewhere)
  /// takes away its threads' notifications, waiting for the account to load after a launch into
  /// the background.
  func received(_ push: PushData, onScreen: Bool) async {
    switch push.kind {
    case "message" where onScreen:
      guard let model = app?.mail, Push.isForAccount(push.account, signedInEmail: model.email)
      else { return }
      await model.refreshForPush()
    case "clear":
      guard let clear = push.clear, let model = await loadedModel(),
        Push.isForAccount(clear.account, signedInEmail: model.email)
      else { return }
      await removeDelivered(threadIds: Set(clear.threadIds))
    default:
      return
    }
  }

  // takes away the notifications about these threads, new mail and reminders alike.
  private func removeDelivered(threadIds: Set<String>) async {
    guard !threadIds.isEmpty else { return }
    let center = UNUserNotificationCenter.current()
    let delivered = await center.deliveredNotifications()
    let gone = delivered.filter { notification in
      threadIds.contains(PushData(notification.request.content.userInfo).threadId)
    }
    center.removeDeliveredNotifications(withIdentifiers: gone.map(\.request.identifier))
  }

  // the session's mail, waiting for it after a launch into the background; nil when signed out.
  private func loadedModel() async -> MailModel? {
    let clock = ContinuousClock()
    let deadline = clock.now + Self.modelWait
    while clock.now < deadline {
      if let model = app?.mail { return model }
      try? await Task.sleep(for: .milliseconds(200))
    }
    return app?.mail
  }

  private func respond(action: String, push: PushData) async {
    if !push.todoId.isEmpty {
      return await respondTodo(action: action, push: push)
    }
    guard !push.threadId.isEmpty else { return }
    switch action {
    case Self.doneAction:
      await done(push)
    case Self.copyAction:
      copy(push.signInCode)
      await done(push)
    case Self.snoozeAction:
      await snooze(push)
    case Self.replyAction:
      open(push, answer: true)
    case UNNotificationDefaultActionIdentifier:
      open(push, answer: false)
    default:
      return
    }
  }

  // a todo's snooze reminder: Done marks it done; a tap opens the Todos view at it, highlighted
  // a moment, unless it is done by now.
  // The tap's opening runs on its own, so the notification's handler returns at once.
  private func respondTodo(action: String, push: PushData) async {
    if action == UNNotificationDefaultActionIdentifier {
      Task {
        guard let model = await loadedModel(),
          Push.isForAccount(push.account, signedInEmail: model.email)
        else { return }
        await model.openTodo(push.todoId)
      }
      return
    }
    guard action == Self.doneAction else { return }
    guard let model = await loadedModel(),
      Push.isForAccount(push.account, signedInEmail: model.email),
      await model.todoDoneFromNotification(push.todoId)
    else {
      return await notifyFailed("Couldn't mark as done", push)
    }
  }

  private func open(_ push: PushData, answer: Bool) {
    guard let model = app?.mail, Push.isForAccount(push.account, signedInEmail: model.email) else {
      return
    }
    model.notificationOpen = NotificationOpen(
      threadId: push.threadId, answer: answer, messageId: answer ? push.messageId : "")
  }

  // puts a sign-in code on the pasteboard, kept to this phone (no Universal Clipboard), as
  // Android marks its clip sensitive.
  private func copy(_ code: String) {
    guard !code.isEmpty else { return }
    UIPasteboard.general.setItems(
      [[UTType.plainText.identifier: code]], options: [.localOnly: true])
  }

  // done through the app's own change queue, as Android's: kept on the device before the app
  // can be suspended, and sent to Gmail when it can be.
  private func done(_ push: PushData) async {
    guard let model = await loadedModel(),
      Push.isForAccount(push.account, signedInEmail: model.email)
    else {
      return await notifyFailed("Couldn't mark as done", push)
    }
    await model.doneFromNotification(push.threadId)
    _ = await model.sendQueued(within: Self.sendWait)
  }

  // snoozes to the time the button named while still ahead, else the sheet's first time now.
  private func snooze(_ push: PushData) async {
    guard let model = await loadedModel(),
      Push.isForAccount(push.account, signedInEmail: model.email)
    else {
      return await notifyFailed("Couldn't snooze", push)
    }
    let named = UserDefaults.standard.object(forKey: Self.snoozeAtKey) as? Int64
    let now = Date().epochMs
    let until = Date(
      epochMs: named.flatMap { $0 > now ? $0 : nil }
        ?? NotificationRules.notificationSnoozeTime(stats: model.account.snoozeStats, now: now))
    guard await model.snoozeFromNotification(push.threadId, until: until) else {
      return await notifyFailed("Couldn't snooze", push)
    }
    _ = await model.sendQueued(within: Self.sendWait)
    registerCategories()
  }

  // says an action didn't go through, in place of its notification: tapping it opens the
  // thread, or the todo.
  private func notifyFailed(_ title: String, _ push: PushData) async {
    let content = UNMutableNotificationContent()
    let todo = !push.todoId.isEmpty
    content.title = title
    content.body = todo ? "Tap to open the todo." : "Tap to open the thread."
    content.threadIdentifier = todo ? NotificationKinds.reminderGroup : push.threadId
    content.userInfo =
      todo
      ? ["kind": "failed", "todoId": push.todoId, "account": push.account]
      : ["kind": "failed", "threadId": push.threadId, "account": push.account]
    let identifier =
      todo
      ? SnoozeReminderIds.request(SnoozeReminders.todoItemId(push.todoId))
      : "failed:\(push.threadId)"
    let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    try? await UNUserNotificationCenter.current().add(request)
  }
}

// the completion-handler forms, called back on the main thread: UIKit asserts when the async
// forms' completion comes from elsewhere.
extension PushCenter: @preconcurrency UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let push = PushData(notification.request.content.userInfo)
    // a snooze ending while the app is on screen shows in the list, as on Android.
    if push.kind == SnoozeReminderCenter.kind { return completionHandler([]) }
    guard push.kind == "message" else { return completionHandler([.banner, .list]) }
    completionHandler([])
    Task { await received(push, onScreen: true) }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let push = PushData(response.notification.request.content.userInfo)
    let action = response.actionIdentifier
    Task {
      await respond(action: action, push: push)
      completionHandler()
    }
  }
}

extension PushCenter: MessagingDelegate {
  nonisolated func messaging(_ messaging: Messaging, didReceiveRegistration installationId: String?)
  {
    guard let installationId else { return }
    Task { @MainActor in await PushDevices.shared.tokenIssued(installationId) }
  }
}
