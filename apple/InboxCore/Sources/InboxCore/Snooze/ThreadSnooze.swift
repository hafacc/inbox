import Foundation

/// a `history.list` record with its history id, as the scan for newer mail reads it.
public struct ScannedRecord: Sendable, Hashable, Codable {
  /// the record's history id.
  public let id: String
  /// the record's changes.
  public let record: HistoryRecord

  /// make a scanned record from its id and changes.
  public init(id: String, record: HistoryRecord) {
    self.id = id
    self.record = record
  }

  /// decode a record's id and changes from one object, as `history.list` returns it.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    record = try HistoryRecord(from: decoder)
  }

  /// encode the id and changes as one object.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try record.encode(to: encoder)
  }

  private enum CodingKeys: String, CodingKey {
    case id
  }
}

/// `users/{uid}/threads/{threadId}` as this app reads it; stored, `snoozeUntil` is a local wall
/// time with no zone, read in this device's zone.
public struct SnoozeDoc: Sendable, Hashable, Codable {
  /// when the snooze ends, epoch milliseconds in this device's zone; nil when not snoozed.
  public let snoozeUntil: Int64?
  /// the thread's Gmail historyId when it was snoozed.
  public let snoozeWatermark: String?

  /// make a doc from its fields.
  public init(snoozeUntil: Int64?, snoozeWatermark: String?) {
    self.snoozeUntil = snoozeUntil
    self.snoozeWatermark = snoozeWatermark
  }
}

/// where a thread stands with its snooze.
public enum SnoozeStatus: String, Sendable, Hashable, Codable {
  /// never snoozed, or cleared.
  case none
  /// still hidden.
  case snoozed
  /// the time passed with no new message.
  case lapsed
  /// a newer message arrived in the inbox.
  case woken
}

/// snoozed threads that got a message after their watermark, by where the message arrived.
public struct NewerMail: Sendable, Hashable {
  /// threads a newer message arrived in the inbox in; their snoozes end.
  public let inInbox: Set<String>
  /// threads a newer message arrived in outside the inbox (a Gmail filter skipped it); still
  /// snoozed.
  public let skippedInbox: Set<String>
}

/// a snoozed thread's state, derived and never written when a snooze ends
/// (`shared/src/thread-snooze.ts`).
public enum ThreadSnooze {
  private static let inbox = "INBOX"
  private static let draft = "DRAFT"
  private static let notArrivals = ["DRAFT", "SENT", "SPAM", "TRASH"]

  /// a thread's snooze status at `now`; derived, so nothing is written when a snooze ends.
  public static func snoozeStatus(_ doc: SnoozeDoc?, now: Int64, hasNewerMessage: Bool)
    -> SnoozeStatus
  {
    guard let snoozeUntil = doc?.snoozeUntil else { return .none }
    if hasNewerMessage {
      return .woken
    } else {
      return snoozeUntil > now ? .snoozed : .lapsed
    }
  }

  /// sort the messages `history.list` records added after each thread's watermark by whether they
  /// arrived in the inbox.
  ///
  /// Labels are per message, so only the new message's own labels count. A message that gains
  /// INBOX in a later record of the same scan arrived without it. Drafts, spam, trash and mail the
  /// account sent itself (unless it landed in the inbox, a note to self) count as neither.
  public static func newerMail(_ records: [ScannedRecord], watermarks: [String: String])
    -> NewerMail
  {
    var gainedInbox: Set<String> = []
    for scanned in records {
      for change in scanned.record.labelsAdded ?? [] where change.labelIds?.contains(inbox) == true
      {
        gainedInbox.insert(change.message.id)
      }
    }
    var inInbox: Set<String> = []
    var skippedInbox: Set<String> = []
    for scanned in records {
      for change in scanned.record.messagesAdded ?? [] {
        let message = change.message
        guard let watermark = watermarks[message.threadId],
          Wake.compareHistoryIds(scanned.id, watermark) > 0
        else { continue }
        let labels = message.labelIds ?? []
        let arrivedInInbox = labels.contains(inbox) && !gainedInbox.contains(message.id)
        if arrivedInInbox && !labels.contains(draft) {
          inInbox.insert(message.threadId)
        } else if !notArrivals.contains(where: labels.contains) {
          skippedInbox.insert(message.threadId)
        }
      }
    }
    return NewerMail(inInbox: inInbox, skippedInbox: skippedInbox)
  }

  /// the date a thread sorts by in the inbox: its newest message, or when its snooze ended if
  /// later.
  public static func inboxSortDate(_ lastDate: Int64, _ doc: SnoozeDoc?, _ status: SnoozeStatus)
    -> Int64
  {
    if status == .lapsed, let snoozeUntil = doc?.snoozeUntil {
      return max(lastDate, snoozeUntil)
    } else {
      return lastDate
    }
  }

  /// whether a fresh Gmail copy shows a still-snoozed thread was archived elsewhere, which counts
  /// as Done, so its snooze should be dropped.
  ///
  /// Only for a snooze still in the future, only when this device has no change of its own on the
  /// thread still on its way to Gmail, and only for a copy newer than the snooze's watermark.
  public static func snoozeArchivedElsewhere(
    _ doc: SnoozeDoc?, gmailLabelIds: [String], gmailHistoryId: String?, now: Int64,
    hasLocalChange: Bool
  ) -> Bool {
    guard let doc, let snoozeUntil = doc.snoozeUntil, snoozeUntil > now else { return false }
    if hasLocalChange || gmailLabelIds.contains(inbox) { return false }
    if let watermark = doc.snoozeWatermark, let gmailHistoryId {
      return Wake.compareHistoryIds(gmailHistoryId, watermark) > 0
    } else {
      return false
    }
  }
}
