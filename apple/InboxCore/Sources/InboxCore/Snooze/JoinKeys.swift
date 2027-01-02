import Foundation

/// the headers and date of one message (draft or not) that joining reads.
public struct JoinKeyMessage: Sendable, Hashable, Codable {
  /// its `Message-ID` header, or nil.
  public let messageId: String?
  /// its `In-Reply-To` header, or nil.
  public let inReplyTo: String?
  /// its `References` header, or nil.
  public let references: String?
  /// its date, epoch milliseconds.
  public let date: Int64

  /// make a message from its headers and date.
  public init(messageId: String?, inReplyTo: String?, references: String?, date: Int64) {
    self.messageId = messageId
    self.inReplyTo = inReplyTo
    self.references = references
    self.date = date
  }
}

/// what joining reads of a thread, as its summary keeps it (TS `JoinKeys`).
public struct ThreadJoinKeys: Sendable, Hashable, Codable {
  /// each message's `Message-ID`, in order, without repeats.
  public let messageIds: [String]
  /// the ids its messages' `In-Reply-To` and `References` name, in order, without repeats; empty
  /// unless the thread has the hidden subject.
  public let answers: [String]
  /// its earliest message's date, epoch milliseconds; 0 with no messages.
  public let firstDate: Int64
}

/// what a thread's summary keeps for joining split encrypted replies (`shared/src/join-keys.ts`).
public enum JoinKeys {
  /// the `<…>` message ids a `Message-ID`, `In-Reply-To` or `References` header names, in order.
  public static func messageIdsIn(_ header: String?) -> [String] {
    guard let header else { return [] }
    // a scan rather than a Swift Regex, whose `\s` is not JavaScript's.
    let scalars = Array(header.unicodeScalars)
    var ids: [String] = []
    var start = 0
    while start < scalars.count {
      guard scalars[start] == "<" else {
        start += 1
        continue
      }
      var end = start + 1
      while end < scalars.count && !isBoundary(scalars[end]) { end += 1 }
      if end > start + 1 && end < scalars.count && scalars[end] == ">" {
        var id = String.UnicodeScalarView()
        id.append(contentsOf: scalars[start...end])
        ids.append(String(id))
        start = end + 1
      } else {
        start += 1
      }
    }
    return ids
  }

  private static func isBoundary(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "<" || scalar == ">" || JavaScriptText.isWhitespace(scalar)
  }

  /// the join keys of a thread from all its messages, drafts included: each one's `Message-ID`
  /// (its first `<…>`), and when the thread has the hidden subject the ids its replies name.
  public static func joinKeys(_ messages: [JoinKeyMessage], hiddenSubject: Bool) -> ThreadJoinKeys {
    let messageIds = unique(
      messages.flatMap { message in messageIdsIn(message.messageId).prefix(1) })
    let answers =
      hiddenSubject
      ? unique(
        messages.flatMap { message in
          messageIdsIn(message.inReplyTo) + messageIdsIn(message.references)
        })
      : []
    let firstDate = messages.map(\.date).min() ?? 0
    return ThreadJoinKeys(messageIds: messageIds, answers: answers, firstDate: firstDate)
  }

  private static func unique(_ ids: [String]) -> [String] {
    var seen: Set<String> = []
    return ids.filter { id in seen.insert(id).inserted }
  }
}
