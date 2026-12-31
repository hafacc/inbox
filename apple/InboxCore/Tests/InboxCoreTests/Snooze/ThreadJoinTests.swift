import Foundation
import Testing

@testable import InboxCore

/// joined rows' encrypted mark and an open joined row's messages, as Android's `ThreadJoinsTest`.
@Suite struct ThreadJoinTests {
  private struct Summary: JoinSummary, Equatable {
    var id: String
    var historyId = "1"
    var subject = Pgp.obscuredSubject
    var snippet = ""
    var senders: [JoinPerson] = []
    var messageCount = 1
    var lastDate: Int64 = 0
    var sentDate: Int64 = 0
    var labelIds: [String] = []
    var unread = false
    var gmailMessages: [GmailThreadMessage] = []
    var encrypted = false
  }

  private struct Message: JoinDetailMessage, Equatable {
    var id: String
    var dateMs: Int64
    var threadId: String
  }

  private struct Detail: JoinDetail, Equatable {
    var id: String
    var subject: String
    var messages: [Message]
  }

  @Test func groupsByEachMember() {
    let threads = [
      JoinThread(
        id: "b", hiddenSubject: true, messageIds: ["<b1@x>"], answers: ["<a1@x>"], firstDate: 2),
      JoinThread(id: "a", hiddenSubject: false, messageIds: ["<a1@x>"], answers: [], firstDate: 1),
      JoinThread(id: "c", hiddenSubject: false, messageIds: ["<c1@x>"], answers: [], firstDate: 0),
    ]
    #expect(ThreadJoins.joinedGroups(threads) == ["a": ["a", "b"], "b": ["a", "b"]])
  }

  @Test func encryptedWhenAnyMemberIs() {
    let joined = ThreadJoins.joinSummaries([
      Summary(id: "a"), Summary(id: "b", encrypted: true),
    ])
    #expect(joined.id == "a")
    #expect(joined.encrypted)
    #expect(!ThreadJoins.joinSummaries([Summary(id: "a"), Summary(id: "b")]).encrypted)
  }

  @Test func mergesMessagesByDateKeepingEachThread() {
    let lead = Detail(
      id: "a", subject: Pgp.obscuredSubject,
      messages: [
        Message(id: "a1", dateMs: 100, threadId: "a"),
        Message(id: "a2", dateMs: 300, threadId: "a"),
      ])
    let split = Detail(
      id: "b", subject: Pgp.obscuredSubject,
      messages: [
        Message(id: "b1", dateMs: 200, threadId: ""), Message(id: "b2", dateMs: 400, threadId: ""),
      ])
    let merged = ThreadJoins.mergeDetails([lead, split])
    #expect(merged.id == "a")
    #expect(merged.messages.map(\.id) == ["a1", "b1", "a2", "b2"])
    #expect(merged.messages.map(\.threadId) == ["a", "b", "a", "b"])
    #expect(ThreadJoins.mergeDetails([lead]) == lead)
  }

  @Test func mergedSubjectSkipsTheHiddenOne() {
    let lead = Detail(id: "a", subject: Pgp.obscuredSubject, messages: [])
    let plain = Detail(id: "b", subject: "Lunch", messages: [])
    #expect(ThreadJoins.mergeDetails([lead, plain]).subject == "Lunch")
    let hidden = Detail(id: "b", subject: " ", messages: [])
    #expect(ThreadJoins.mergeDetails([lead, hidden]).subject == Pgp.obscuredSubject)
  }
}
