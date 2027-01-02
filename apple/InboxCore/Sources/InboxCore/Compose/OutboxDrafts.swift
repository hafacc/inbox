import Foundation

/// a Gmail draft as `drafts.list` gives it.
public struct GmailDraftRef: Sendable, Hashable, Codable {
  /// gmail draft id.
  public let draftId: String
  /// gmail message id of its message.
  public let messageId: String
  /// gmail thread id of its message.
  public let threadId: String

  /// make a draft reference.
  public init(draftId: String, messageId: String, threadId: String) {
    self.draftId = draftId
    self.messageId = messageId
    self.threadId = threadId
  }
}

/// an outbox doc as the Outbox's drafts rule sees it.
public struct OutboxDraftDoc: Sendable, Hashable, Codable {
  /// the Gmail draft it sends.
  public let draftId: String
  /// `waiting`, `sending`, `retrying`, `blocked`, `sent` or `failed`.
  public let status: String
  /// the draft's Gmail thread, when the doc names it.
  public let threadId: String?

  /// make a doc.
  public init(draftId: String, status: String, threadId: String? = nil) {
    self.draftId = draftId
    self.status = status
    self.threadId = threadId
  }
}

/// a draft this device is sending: queued here, or its outbox doc just written.
public struct SendingDraft: Sendable, Hashable, Codable {
  /// its Gmail draft id, once saved there.
  public let draftId: String?
  /// its Gmail message id as last saved, when known.
  public let messageId: String?
  /// its Gmail thread, when known.
  public let threadId: String?

  /// make a sending draft.
  public init(draftId: String?, messageId: String?, threadId: String?) {
    self.draftId = draftId
    self.messageId = messageId
    self.threadId = threadId
  }
}

/// the Gmail drafts the Outbox holds.
public struct OutboxDraftSet: Sendable, Hashable {
  /// gmail message ids of the drafts, hidden among a thread's drafts.
  public let messageIds: Set<String>
  /// threads whose every draft is in the Outbox, left out of Drafts and its count.
  public let threadIds: Set<String>
  /// threads with a send the Outbox holds, whose rows say Scheduled.
  public let sendThreadIds: Set<String>
  /// the Gmail draft id of each of `messageIds` where known, to find its outbox doc.
  public let draftIds: [String: String]
  /// threads with a send that failed, whose rows say Not sent.
  public let failedThreadIds: Set<String>

  /// make a set.
  public init(
    messageIds: Set<String>, threadIds: Set<String>, sendThreadIds: Set<String>,
    draftIds: [String: String], failedThreadIds: Set<String>
  ) {
    self.messageIds = messageIds
    self.threadIds = threadIds
    self.sendThreadIds = sendThreadIds
    self.draftIds = draftIds
    self.failedThreadIds = failedThreadIds
  }

  /// no drafts in the Outbox.
  public static let none = OutboxDraftSet(
    messageIds: [], threadIds: [], sendThreadIds: [], draftIds: [:], failedThreadIds: [])
}

/// where a tap on a send in the Outbox opens it.
public enum OutboxOpening: String, Sendable, Hashable, Codable {
  /// its thread, the send at the bottom.
  case thread
  /// the composer, as a new message (or read only while it goes out).
  case composer
}

/// the word a scheduled send's line in its thread starts with.
public enum ScheduledWord: String, Sendable, Hashable, Codable {
  /// waiting, or blocked until it may go.
  case scheduled = "Scheduled"
  /// going out (sending or retrying).
  case sending = "Sending…"
  /// failed.
  case notSent = "Not sent"
}

/// a scheduled send stays a Gmail draft until it goes, but shows only in the Outbox: Drafts, its
/// count and a thread's drafts leave out every draft an outbox doc not yet sent names
/// (`shared/src/outbox-drafts.ts`).
public enum OutboxDrafts {
  /// the draft ids outbox docs name that the outbox still holds: every doc but a sent one.
  public static func outboxDraftIds(_ docs: [OutboxDraftDoc]) -> Set<String> {
    Set(docs.filter { doc in doc.status != "sent" }.map(\.draftId))
  }

  /// which of Gmail's drafts the Outbox holds.
  ///
  /// those outbox docs (`docs`) or this device's sends (`sending`) name. `drafts` is Gmail's last
  /// listing and `listedFor` the drafts the Outbox held when it was made. A held draft that listing
  /// leaves out but wasn't made for (it is newer) still leaves Drafts, by the thread the device or
  /// its doc names; one it was made for is gone. A thread a held draft not gone is in, by the
  /// listing, the device or its doc, has a send the Outbox holds; one whose doc failed has a failed
  /// send.
  public static func outboxDrafts(
    _ drafts: [GmailDraftRef], docs: [OutboxDraftDoc], sending: [SendingDraft] = [],
    listedFor: Set<String> = []
  ) -> OutboxDraftSet {
    var held = outboxDraftIds(docs)
    for send in sending {
      if let draftId = send.draftId { held.insert(draftId) }
    }
    var messageIds = Set<String>()
    var sendThreadIds = Set<String>()
    var failedThreadIds = Set<String>()
    let failed = Set(docs.filter { doc in doc.status == "failed" }.map(\.draftId))
    var draftIds: [String: String] = [:]
    var outboxThreads = Set<String>()
    var draftThreads = Set<String>()
    var listed = Set<String>()
    for draft in drafts {
      listed.insert(draft.draftId)
      if held.contains(draft.draftId) {
        messageIds.insert(draft.messageId)
        draftIds[draft.messageId] = draft.draftId
        outboxThreads.insert(draft.threadId)
        sendThreadIds.insert(draft.threadId)
        if failed.contains(draft.draftId) { failedThreadIds.insert(draft.threadId) }
      } else {
        draftThreads.insert(draft.threadId)
      }
    }
    // a draft not yet saved isn't in Drafts at all.
    func unlisted(_ draftId: String?) -> Bool {
      if let draftId {
        return !listed.contains(draftId) && !listedFor.contains(draftId)
      } else {
        return false
      }
    }
    for send in sending {
      if let messageId = send.messageId {
        messageIds.insert(messageId)
        if let draftId = send.draftId { draftIds[messageId] = draftId }
      }
      if let threadId = send.threadId, !threadId.isEmpty { sendThreadIds.insert(threadId) }
      if let threadId = send.threadId, unlisted(send.draftId) { outboxThreads.insert(threadId) }
    }
    for doc in docs {
      guard doc.status != "sent", let threadId = doc.threadId, !threadId.isEmpty else { continue }
      // one the listing was made for and left out is gone.
      if listed.contains(doc.draftId) || unlisted(doc.draftId) {
        sendThreadIds.insert(threadId)
        if doc.status == "failed" { failedThreadIds.insert(threadId) }
      }
      if unlisted(doc.draftId) { outboxThreads.insert(threadId) }
    }
    return OutboxDraftSet(
      messageIds: messageIds, threadIds: outboxThreads.subtracting(draftThreads),
      sendThreadIds: sendThreadIds, draftIds: draftIds, failedThreadIds: failedThreadIds)
  }

  /// drafts' count: Gmail's thread count for the `DRAFT` label less the threads only the Outbox
  /// holds.
  public static func draftThreadCount(_ labelThreads: Int, outbox: OutboxDraftSet) -> Int {
    max(0, labelThreads - outbox.threadIds.count)
  }

  /// whether a thread shows only in the Outbox: it has no message but drafts (`sentOrReceived` is
  /// how many it has that aren't drafts) and every draft in it is one the Outbox holds.
  public static func onlyInOutbox(
    _ threadId: String, sentOrReceived: Int, outbox: OutboxDraftSet
  ) -> Bool {
    sentOrReceived == 0 && outbox.threadIds.contains(threadId)
  }

  /// where a tap on a send in the Outbox opens it: its thread for a reply, one whose thread has
  /// messages sent or received (`sentOrReceived` of them), while it hasn't gone (`status` waiting,
  /// retrying, blocked or failed); else the composer, as for a new message or one going out now.
  public static func outboxOpening(_ status: String, sentOrReceived: Int) -> OutboxOpening {
    let pending = ["waiting", "retrying", "blocked", "failed"].contains(status)
    return pending && sentOrReceived > 0 ? .thread : .composer
  }

  /// the word a scheduled send's line in its thread starts with, by its outbox doc's `status`:
  /// Sending… while it goes out (sending or retrying), Not sent once it failed, else Scheduled
  /// (waiting, or blocked until it may go).
  public static func scheduledWord(_ status: String) -> ScheduledWord {
    if status == "sending" || status == "retrying" {
      return .sending
    } else if status == "failed" {
      return .notSent
    } else {
      return .scheduled
    }
  }
}
