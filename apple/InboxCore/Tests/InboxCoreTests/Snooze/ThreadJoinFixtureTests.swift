import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadJoinFixtureTests {
  /// a summary holding exactly the fields joining combines.
  private struct FixtureSummary: JoinSummary, Decodable, Equatable {
    var id: String
    var historyId: String
    var subject: String
    var snippet: String
    var senders: [JoinPerson]
    var messageCount: Int
    var lastDate: Int64
    var sentDate: Int64
    var labelIds: [String]
    var unread: Bool
    var gmailMessages: [GmailThreadMessage]
    var encrypted = false

    // the fixtures leave out whether a thread is encrypted.
    private enum CodingKeys: String, CodingKey {
      case id, historyId, subject, snippet, senders, messageCount, lastDate, sentDate, labelIds
      case unread, gmailMessages
    }
  }

  let cases: JSONValue

  init() throws {
    cases = try fixture("thread-join-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  @Test func joins() throws {
    for testCase in try section("joins") {
      let threads = try #require(testCase["threads"]).decode([JoinThread].self)
      let expected = try #require(testCase["expect"]).decode([[String]].self)
      #expect(ThreadJoins.joinThreads(threads) == expected, caseName(testCase))
    }
  }

  @Test func summaries() throws {
    for testCase in try section("summaries") {
      let members = try #require(testCase["members"]).decode([FixtureSummary].self)
      let expected = try #require(testCase["expect"]).decode(FixtureSummary.self)
      #expect(ThreadJoins.joinSummaries(members) == expected, caseName(testCase))
    }
  }

  @Test func snooze() throws {
    for testCase in try section("snooze") {
      let members = try #require(testCase["members"]).decode([JoinSnoozeMember].self)
      let expected = try #require(testCase["expect"]).decode(JoinedSnooze.self)
      #expect(ThreadJoins.joinedSnooze(members) == expected, caseName(testCase))
    }
  }

  @Test func answered() throws {
    for testCase in try section("answered") {
      #expect(
        ThreadJoins.answeredSearch(snoozeStrings(testCase["answers"]))
          == testCase["search"]?.stringValue,
        caseName(testCase))
    }
  }
}
