import Foundation

/// what joining reads of one loaded Gmail thread.
public struct JoinThread: Sendable, Hashable, Codable {
  /// gmail thread id.
  public let id: String
  /// whether its first message carries the hidden subject encrypted mail goes out with.
  public let hiddenSubject: Bool
  /// the `Message-ID`s of its messages.
  public let messageIds: [String]
  /// the ids its messages' `In-Reply-To` and `References` name; read only when `hiddenSubject`.
  public let answers: [String]
  /// its first message's date, epoch milliseconds.
  public let firstDate: Int64

  /// make a thread from its fields.
  public init(
    id: String, hiddenSubject: Bool, messageIds: [String], answers: [String], firstDate: Int64
  ) {
    self.id = id
    self.hiddenSubject = hiddenSubject
    self.messageIds = messageIds
    self.answers = answers
    self.firstDate = firstDate
  }
}

/// a sender as a row shows it.
public struct JoinPerson: Sendable, Hashable, Codable {
  /// display name, empty when unknown.
  public var name: String
  /// address.
  public var email: String

  /// make a person from a name and address.
  public init(name: String, email: String) {
    self.name = name
    self.email = email
  }
}

/// the fields of a thread's summary that a joined row combines.
public protocol JoinSummary {
  /// gmail thread id.
  var id: String { get }
  /// its latest Gmail history id.
  var historyId: String { get set }
  /// its subject.
  var subject: String { get }
  /// its latest message's snippet.
  var snippet: String { get set }
  /// who wrote in it, in order.
  var senders: [JoinPerson] { get set }
  /// how many messages it has.
  var messageCount: Int { get set }
  /// its latest received message's date, epoch milliseconds.
  var lastDate: Int64 { get set }
  /// its latest sent message's date, epoch milliseconds.
  var sentDate: Int64 { get set }
  /// its labels, sorted.
  var labelIds: [String] { get set }
  /// whether any of its messages is unread.
  var unread: Bool { get set }
  /// whether any of its messages arrived or left encrypted.
  var encrypted: Bool { get set }
  /// its Gmail messages, drafts marked, oldest first.
  var gmailMessages: [GmailThreadMessage] { get set }
}

/// a message of an open thread as merging a joined row reads it.
public protocol JoinDetailMessage {
  /// its date, epoch milliseconds.
  var dateMs: Int64 { get }
  /// the Gmail thread it is in; empty for the thread that holds it.
  var threadId: String { get set }
}

/// an open thread as merging a joined row reads it.
public protocol JoinDetail {
  /// one of its messages.
  associatedtype Message: JoinDetailMessage
  /// gmail thread id.
  var id: String { get }
  /// its subject.
  var subject: String { get set }
  /// its messages, drafts among them, oldest first.
  var messages: [Message] { get set }
}

/// what a joined row's snooze reads of one member.
public struct JoinSnoozeMember: Sendable, Hashable, Codable {
  /// its own snooze status.
  public let status: SnoozeStatus
  /// its snooze's end, epoch milliseconds, or nil.
  public let snoozeUntil: Int64?
  /// its Gmail history id when snoozed, or nil.
  public let watermark: String?
  /// its latest Gmail history id.
  public let historyId: String
  /// whether it is in the inbox.
  public let inInbox: Bool

  /// make a member from its fields.
  public init(
    status: SnoozeStatus, snoozeUntil: Int64?, watermark: String?, historyId: String,
    inInbox: Bool
  ) {
    self.status = status
    self.snoozeUntil = snoozeUntil
    self.watermark = watermark
    self.historyId = historyId
    self.inInbox = inInbox
  }
}

/// a joined row's snooze: its status and when it ends.
public struct JoinedSnooze: Sendable, Hashable, Codable {
  /// the row's snooze status.
  public let status: SnoozeStatus
  /// the latest end of its members' snoozes, epoch milliseconds, or nil.
  public let snoozeUntil: Int64?
}

/// joining encrypted replies Gmail files in threads of their own back to the thread they answer
/// (`shared/src/thread-joins.ts`).
public enum ThreadJoins {
  /// most `Message-ID`s the search for the threads an encrypted reply answers names.
  public static let maxAnsweredSearchIds = 20

  /// the Gmail search for the threads holding the messages an encrypted reply answers: the first
  /// `maxAnsweredSearchIds` of a summary's answers as `rfc822msgid:` terms; nil for none.
  public static func answeredSearch(_ answers: [String]) -> String? {
    let terms = answers.prefix(maxAnsweredSearchIds).map { id in
      var bare = Substring(id)
      if bare.hasPrefix("<") { bare = bare.dropFirst() }
      if bare.hasSuffix(">") { bare = bare.dropLast() }
      return "rfc822msgid:\(bare)"
    }
    return terms.isEmpty ? nil : terms.joined(separator: " OR ")
  }

  /// the loaded threads that show as one row, each group oldest first (its first thread leads and
  /// gives the row its id); threads joined to nothing are left out.
  ///
  /// A thread with the hidden subject joins the loaded thread holding a message it answers, and
  /// joins chain, so a reply to a reply lands in the same row. A thread that isn't loaded joins
  /// nothing.
  public static func joinThreads(_ threads: [JoinThread]) -> [[String]] {
    var holder: [String: String] = [:]
    for thread in threads {
      for messageId in thread.messageIds where holder[messageId] == nil {
        holder[messageId] = thread.id
      }
    }
    var parent: [String: String] = [:]
    func root(_ id: String) -> String {
      var at = id
      while let next = parent[at] { at = next }
      return at
    }
    for thread in threads where thread.hiddenSubject {
      for answered in thread.answers {
        guard let other = holder[answered], other != thread.id else { continue }
        let from = root(thread.id)
        let to = root(other)
        if from != to { parent[from] = to }
      }
    }
    var order: [String: Int] = [:]
    var byId: [String: JoinThread] = [:]
    for (index, thread) in threads.enumerated() {
      order[thread.id] = index
      byId[thread.id] = thread
    }
    var groups: [String: [String]] = [:]
    var groupOrder: [String] = []
    for thread in threads {
      let key = root(thread.id)
      if groups[key] == nil { groupOrder.append(key) }
      if groups[key]?.contains(thread.id) != true { groups[key, default: []].append(thread.id) }
    }
    let joined = groupOrder.compactMap { key in groups[key] }
      .filter { group in group.count > 1 }
      .map { group in
        group.sorted { left, right in
          let leftDate = byId[left]?.firstDate ?? 0
          let rightDate = byId[right]?.firstDate ?? 0
          return leftDate != rightDate
            ? leftDate < rightDate : (order[left] ?? 0) < (order[right] ?? 0)
        }
      }
    return joined.enumerated()
      .sorted { left, right in
        let leftLead = order[left.element[0]] ?? 0
        let rightLead = order[right.element[0]] ?? 0
        return leftLead != rightLead ? leftLead < rightLead : left.offset < right.offset
      }
      .map(\.element)
  }

  /// each joined thread among `threads` (see ``joinThreads(_:)``), by its id.
  ///
  /// the threads of its row, the lead first. Threads joined to nothing are left out.
  public static func joinedGroups(_ threads: [JoinThread]) -> [String: [String]] {
    var groups: [String: [String]] = [:]
    for group in joinThreads(threads) {
      for id in group { groups[id] = group }
    }
    return groups
  }

  /// one row's summary for a joined group, `members` lead first: the lead's id and subject, the
  /// newest member's snippet, senders in order without repeats, the counts added up, the latest
  /// dates and history id, every label, unread and encrypted when any member is, and every
  /// member's messages.
  public static func joinSummaries<Summary: JoinSummary>(_ members: [Summary]) -> Summary {
    let lead = members[0]
    let newest = members.dropFirst().reduce(lead) { best, member in
      member.lastDate > best.lastDate ? member : best
    }
    var senders: [JoinPerson] = []
    for member in members {
      for person in member.senders {
        if let index = senders.firstIndex(where: { entry in entry.email == person.email }) {
          if senders[index].name.isEmpty && !person.name.isEmpty {
            senders[index].name = person.name
          }
        } else {
          senders.append(person)
        }
      }
    }
    var joined = lead
    joined.historyId = members.reduce(lead.historyId) { best, member in
      Wake.compareHistoryIds(member.historyId, best) > 0 ? member.historyId : best
    }
    joined.snippet = newest.snippet
    joined.senders = senders
    joined.messageCount = members.reduce(0) { sum, member in sum + member.messageCount }
    joined.lastDate = members.map(\.lastDate).max() ?? lead.lastDate
    joined.sentDate = members.map(\.sentDate).max() ?? lead.sentDate
    joined.labelIds = Array(Set(members.flatMap(\.labelIds))).sorted(by: JavaScriptText.precedes)
    joined.unread = members.contains { member in member.unread }
    joined.encrypted = members.contains { member in member.encrypted }
    joined.gmailMessages = members.flatMap(\.gmailMessages)
    return joined
  }

  /// a joined row's snooze.
  ///
  /// Snoozing the row snoozes each member, and any new reply ends it: a member woken by a new
  /// message, or a member with no snooze (a reply Gmail split off after the snooze) that is in the
  /// inbox with history newer than the snooze. Otherwise the row is snoozed while any member is,
  /// lapsed once they all have, and not snoozed when none ever was.
  public static func joinedSnooze(_ members: [JoinSnoozeMember]) -> JoinedSnooze {
    let snoozed = members.filter { member in member.status != .none }
    if snoozed.isEmpty { return JoinedSnooze(status: .none, snoozeUntil: nil) }
    let until = snoozed.map { member in member.snoozeUntil ?? 0 }.max() ?? 0
    let watermarks = snoozed.compactMap(\.watermark)
    let newerReply = members.contains { member in
      member.status == .none && member.inInbox
        && watermarks.contains { watermark in
          Wake.compareHistoryIds(member.historyId, watermark) > 0
        }
    }
    if newerReply || snoozed.contains(where: { member in member.status == .woken }) {
      return JoinedSnooze(status: .woken, snoozeUntil: until)
    } else if snoozed.contains(where: { member in member.status == .snoozed }) {
      return JoinedSnooze(status: .snoozed, snoozeUntil: until)
    } else {
      return JoinedSnooze(status: .lapsed, snoozeUntil: until)
    }
  }

  /// the open row's threads as one.
  ///
  /// every message (drafts among them) of `members` by date, each keeping its own thread's id; the
  /// first member's id, and its subject unless that is the hidden one and another member's isn't. A
  /// single member comes back as it is.
  public static func mergeDetails<Detail: JoinDetail>(_ members: [Detail]) -> Detail {
    guard members.count > 1 else { return members[0] }
    var merged = members[0]
    merged.subject =
      members.map(\.subject).first { subject in
        !subject.allSatisfy(\.isWhitespace) && subject != Pgp.obscuredSubject
      } ?? merged.subject
    let owned = members.flatMap { member in
      member.messages.map { message in
        var message = message
        if message.threadId.isEmpty { message.threadId = member.id }
        return message
      }
    }
    merged.messages = owned.enumerated()
      .sorted { left, right in
        left.element.dateMs != right.element.dateMs
          ? left.element.dateMs < right.element.dateMs : left.offset < right.offset
      }
      .map(\.element)
    return merged
  }
}
