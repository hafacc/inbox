import Foundation
import InboxCore

/// an encrypted reply Gmail split into a thread of its own shown in the row of the thread it
/// answers, as Android's list does, through InboxCore's `ThreadJoins`.
enum RowJoins {
  /// the threads of each joined row among `ids`, keyed by each thread's id.
  ///
  /// each list holds its row's threads, the lead first. Threads with no summary, or joined to
  /// nothing, are left out.
  static func groups(_ ids: [String], threads: [String: ThreadSummary]) -> [String: [String]] {
    ThreadJoins.joinedGroups(ids.compactMap { threads[$0]?.joinThread })
  }

  /// one row's summary for a joined group, `members` lead first (`ThreadJoins.joinSummaries`),
  /// with the lead's decrypted subject, else any member's, and the newest decrypted text.
  static func summary(_ members: [ThreadSummary]) -> ThreadSummary {
    var joined = ThreadJoins.joinSummaries(members.map(JoiningSummary.init)).summary
    joined.hasDraft = members.contains(where: \.hasDraft)
    let previews = members.compactMap(\.preview)
    if let newest = previews.max(by: { $0.date < $1.date }) {
      joined.preview = DecryptedPreview(
        subject: previews.map(\.subject).first { !$0.isEmpty } ?? "", snippet: newest.snippet,
        date: newest.date)
    }
    return joined
  }

  /// a joined row's snooze from each member's (`ThreadJoins.joinedSnooze`), at `now`, with the
  /// threads newer mail woke.
  static func snooze(
    _ members: [ThreadSummary], snoozes: [String: ThreadSnoozeDoc], woken: Set<String>, now: Date
  ) -> JoinedSnooze {
    ThreadJoins.joinedSnooze(
      members.map { member in
        let doc = snoozes[member.id]?.snoozeDoc()
        return JoinSnoozeMember(
          status: ThreadSnooze.snoozeStatus(
            doc, now: now.epochMs, hasNewerMessage: woken.contains(member.id)),
          snoozeUntil: doc?.snoozeUntil, watermark: doc?.snoozeWatermark,
          historyId: member.historyId ?? "0", inInbox: member.inInbox)
      })
  }

  /// the open row's threads as one (`ThreadJoins.mergeDetails`), carrying every label.
  static func merge(_ members: [MailThread]) -> MailThread {
    var merged = ThreadJoins.mergeDetails(members)
    merged.labelIds = members.reduce(into: Set<String>()) { labels, member in
      labels.formUnion(member.labelIds)
    }
    return merged
  }
}

extension ThreadSummary {
  /// what joining reads of the thread.
  var joinThread: JoinThread {
    JoinThread(
      id: id, hiddenSubject: subject == Pgp.obscuredSubject, messageIds: messageIds,
      answers: answers, firstDate: firstDate.epochMs)
  }
}

extension MailThread: JoinDetail {}

extension MailMessage: JoinDetailMessage {
  /// its date, epoch milliseconds.
  var dateMs: Int64 { date.epochMs }
}

// a summary as joining combines it.
private struct JoiningSummary: JoinSummary {
  var summary: ThreadSummary

  var id: String { summary.id }
  var subject: String { summary.subject }
  var historyId: String {
    get { summary.historyId ?? "0" }
    set { summary.historyId = newValue }
  }
  var snippet: String {
    get { summary.snippet }
    set { summary.snippet = newValue }
  }
  var senders: [JoinPerson] {
    get { summary.senders.map { JoinPerson(name: $0.name, email: $0.email) } }
    set { summary.senders = newValue.map { Person(name: $0.name, email: $0.email) } }
  }
  var messageCount: Int {
    get { summary.messageCount }
    set { summary.messageCount = newValue }
  }
  var lastDate: Int64 {
    get { summary.lastDate.epochMs }
    set { summary.lastDate = Date(epochMs: newValue) }
  }
  var sentDate: Int64 {
    get { summary.sentDate.epochMs }
    set { summary.sentDate = Date(epochMs: newValue) }
  }
  var labelIds: [String] {
    get { summary.labelIds.sorted() }
    set { summary.labelIds = Set(newValue) }
  }
  // unread is the UNREAD label, which the labels already carry.
  var unread: Bool {
    get { summary.unread }
    set {}
  }
  var encrypted: Bool {
    get { summary.encrypted }
    set { summary.encrypted = newValue }
  }
  var gmailMessages: [GmailThreadMessage] {
    get { summary.gmailMessages }
    set { summary.gmailMessages = newValue }
  }
}
