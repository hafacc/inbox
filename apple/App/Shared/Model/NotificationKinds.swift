import Foundation
import UserNotifications

/// the categories of the phone's notifications and the reminders' group, which the app and its
/// notification extension both use, as Android's `Notifier` has its actions, channels and groups.
enum NotificationKinds {
  /// the category the server's new-mail pushes name: Done, Snooze and Reply.
  static let message = "message"
  /// the new-mail category whose answer is Reply all.
  static let messageReplyAll = "message.all"
  /// the new-mail category without Done, for a push with no action token.
  static let messageNoDone = "message.nodone"
  /// the new-mail category without Done whose answer is Reply all.
  static let messageReplyAllNoDone = "message.all.nodone"
  /// the category the server's new-mail pushes name when the mail carries a sign-in code.
  ///
  /// its buttons are Copy code, Done and Reply. The extension swaps it for one whose button names
  /// the code (`code`).
  static let messageCode = "message.code"
  /// the sign-in-code category without Done, which the extension starts a push with no action
  /// token in.
  static let messageCodeNoDone = "message.code.nodone"
  /// the start of the categories the extension registers for a sign-in code, one per code.
  static let codePrefix = "code."
  /// most code categories kept registered once their notifications are gone.
  static let keptCodeCategories = 16
  /// the category of a thread's snooze reminder: Done, Snooze and Reply.
  static let threadReminder = "reminder"
  /// the category of a thread's snooze reminder whose answer is Reply all.
  static let threadReminderReplyAll = "reminder.all"
  /// the category of a todo's reminder, which carries Done.
  static let todo = "todo"
  /// what a stack of new-mail notifications says, made singular for one by
  /// `Localizable.stringsdict`.
  static let mailSummary = "%u new messages"
  /// what a stack of reminders says, made singular for one by `Localizable.stringsdict`.
  static let reminderSummary = "%u reminders"

  /// the group snooze reminders gather in.
  static let reminderGroup = "cc.hafa.inbox.REMINDERS"

  /// the action identifier of Done.
  static let doneAction = "done"
  /// the action identifier of Snooze.
  static let snoozeAction = "snooze"
  /// the action identifier of Reply and Reply all.
  static let replyAction = "reply"
  /// the action identifier of Copy, which copies a sign-in code and marks the thread done.
  static let copyAction = "copy"

  /// the new-mail category with Done (`canDone`) or not, and Reply or Reply all.
  static func message(canDone: Bool, replyAll: Bool) -> String {
    switch (canDone, replyAll) {
    case (true, false): message
    case (true, true): messageReplyAll
    case (false, false): messageNoDone
    case (false, true): messageReplyAllNoDone
    }
  }

  /// the sign-in-code category whose Copy names no code, with Done (`canDone`) or not.
  static func messageCode(canDone: Bool) -> String {
    canDone ? messageCode : messageCodeNoDone
  }

  /// the new-mail category whose first button copies sign-in code `code`, with Done
  /// (`canDone`) or not, and Reply or Reply all.
  static func code(_ code: String, canDone: Bool, replyAll: Bool) -> String {
    "\(codePrefix)\(canDone ? "done" : "nodone").\(replyAll ? "all" : "one").\(code)"
  }

  /// done, with its icon.
  static var done: UNNotificationAction {
    UNNotificationAction(
      identifier: doneAction, title: "Done", options: [],
      icon: UNNotificationActionIcon(systemImageName: "checkmark"))
  }

  /// reply, or Reply all, which opens the app.
  static func reply(replyAll: Bool) -> UNNotificationAction {
    UNNotificationAction(
      identifier: replyAction, title: replyAll ? "Reply all" : "Reply", options: [.foreground],
      icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"))
  }

  /// a new-mail category for mail with a sign-in code.
  ///
  /// its buttons are Copy named `copyTitle`, Done (`canDone`) and Reply or Reply all. A code goes
  /// stale in minutes, so it has no Snooze.
  static func codeCategory(
    _ identifier: String, copyTitle: String, canDone: Bool, replyAll: Bool
  ) -> UNNotificationCategory {
    let copy = UNNotificationAction(
      identifier: copyAction, title: copyTitle, options: [],
      icon: UNNotificationActionIcon(systemImageName: "doc.on.doc"))
    return UNNotificationCategory(
      identifier: identifier,
      actions: [copy] + (canDone ? [done] : []) + [reply(replyAll: replyAll)],
      intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: nil,
      categorySummaryFormat: mailSummary, options: [])
  }

  /// register `categories` in place of all others, keeping the code categories already there:
  /// those of delivered notifications, and the rest while there are at most
  /// `keptCodeCategories`, as the extension may have just added one for a notification still on
  /// its way.
  static func register(_ categories: Set<UNNotificationCategory>) async {
    let center = UNUserNotificationCenter.current()
    let codes = await center.notificationCategories().filter {
      $0.identifier.hasPrefix(codePrefix)
    }
    var kept = codes
    if codes.count > keptCodeCategories {
      let shown = Set(
        await center.deliveredNotifications().map(\.request.content.categoryIdentifier))
      kept = codes.filter { shown.contains($0.identifier) }
    }
    let fresh = Set(categories.map(\.identifier))
    center.setNotificationCategories(
      categories.union(kept.filter { !fresh.contains($0.identifier) }))
  }

  /// add the category for sign-in code `code` to those registered and wait, up to a second,
  /// until iOS has it; returns its identifier.
  static func registerCode(_ code: String, canDone: Bool, replyAll: Bool) async -> String {
    let identifier = Self.code(code, canDone: canDone, replyAll: replyAll)
    let center = UNUserNotificationCenter.current()
    let existing = await center.notificationCategories()
    guard !existing.contains(where: { $0.identifier == identifier }) else { return identifier }
    center.setNotificationCategories(
      existing.union([
        codeCategory(identifier, copyTitle: "Copy \(code)", canDone: canDone, replyAll: replyAll)
      ]))
    for _ in 0..<10 {
      if await center.notificationCategories().contains(where: { $0.identifier == identifier }) {
        break
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    return identifier
  }
}
