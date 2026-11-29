import Foundation

/// a message as a thread's dates read it.
public struct DatedMessage: Sendable, Hashable, Codable {
  /// gmail's `internalDate`, epoch milliseconds.
  public let date: Int64
  /// its Gmail labels.
  public let labelIds: [String]

  /// make a message from its date and labels.
  public init(date: Int64, labelIds: [String]) {
    self.date = date
    self.labelIds = labelIds
  }
}

/// the dates a list can place a thread by, epoch milliseconds (TS `ThreadDates`).
public struct ThreadListDates: Sendable, Hashable, Codable {
  /// its latest received message (not sent by the user), else its latest message.
  public let received: Int64
  /// its latest message sent by the user, else its latest message.
  public let sent: Int64

  /// make dates from their parts.
  public init(received: Int64, sent: Int64) {
    self.received = received
    self.sent = sent
  }
}

/// the dates threads are placed, sorted and dated by in lists (`shared/src/thread-dates.ts`).
public enum ThreadDates {
  private static let sentLabel = "SENT"
  private static let draftLabel = "DRAFT"

  /// the dates a thread is placed, sorted and dated by in lists.
  ///
  /// Every list but Sent uses `received`: the newest message the user didn't send (Gmail's SENT
  /// label marks the ones they did), so a reply of theirs doesn't move the thread. A thread of only
  /// their own messages uses its newest message. Sent uses `sent`: the newest message the user
  /// sent. Drafts count only when the thread has nothing else. The newest date wins wherever it is.
  public static func threadDates(_ messages: [DatedMessage]) -> ThreadListDates {
    let real = messages.filter { message in !message.labelIds.contains(draftLabel) }
    let counted = real.isEmpty ? messages : real
    let own = counted.filter { message in message.labelIds.contains(sentLabel) }
    let received = counted.filter { message in !message.labelIds.contains(sentLabel) }
    let newest = latest(counted)
    return ThreadListDates(
      received: received.isEmpty ? newest : latest(received),
      sent: own.isEmpty ? newest : latest(own))
  }

  /// threads as a list orders them: each thread once, newest first.
  ///
  /// Of a thread listed more than once, the entry with the newest date stays (the first of equals);
  /// equal dates keep list order.
  public static func newestThreadsFirst<Listed>(
    _ threads: [Listed], idOf: (Listed) -> String, dateOf: (Listed) -> Int64
  ) -> [Listed] {
    var kept: [String: (position: Int, thread: Listed, date: Int64)] = [:]
    for thread in threads {
      let id = idOf(thread)
      let date = dateOf(thread)
      if let known = kept[id] {
        if date > known.date { kept[id] = (known.position, thread, date) }
      } else {
        kept[id] = (kept.count, thread, date)
      }
    }
    return kept.values
      .sorted { left, right in
        left.date != right.date ? left.date > right.date : left.position < right.position
      }
      .map(\.thread)
  }

  private static func latest(_ messages: [DatedMessage]) -> Int64 {
    messages.reduce(0) { newest, message in max(newest, message.date) }
  }
}
