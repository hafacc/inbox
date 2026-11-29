/// the ids of the notifications the phone sets for snooze ends, which the app and its
/// notification extension both use.
enum SnoozeReminderIds {
  private static let prefix = "snooze:"

  /// the request id of the reminder for snooze item `itemId` (a thread id, or a todo's
  /// `todo:` id).
  static func request(_ itemId: String) -> String { prefix + itemId }

  /// the snooze item a request id names, or nil when it isn't a reminder's.
  static func itemId(_ requestId: String) -> String? {
    requestId.hasPrefix(prefix) ? String(requestId.dropFirst(prefix.count)) : nil
  }
}
