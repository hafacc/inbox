import Foundation
import Testing

@testable import InboxCore

@Suite struct OutboxDraftFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("outbox-draft-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  private func outbox(_ testCase: JSONValue) throws -> OutboxDraftSet {
    OutboxDrafts.outboxDrafts(
      try #require(testCase["drafts"]).decode([GmailDraftRef].self),
      docs: try #require(testCase["docs"]).decode([OutboxDraftDoc].self),
      sending: try testCase["sending"]?.decode([SendingDraft].self) ?? [],
      listedFor: Set(try testCase["listedFor"]?.decode([String].self) ?? []))
  }

  private struct Summary: Decodable, Equatable {
    let messageIds: [String]
    let threadIds: [String]
    let count: Int
    let sendThreadIds: [String]
    let failedThreadIds: [String]
    let draftIds: [String: String]
  }

  @Test func outboxDrafts() throws {
    for testCase in try section("cases") {
      let outbox = try outbox(testCase)
      let labelThreads = try #require(testCase["labelThreads"]?.intValue)
      let actual = Summary(
        messageIds: outbox.messageIds.sorted(), threadIds: outbox.threadIds.sorted(),
        count: OutboxDrafts.draftThreadCount(labelThreads, outbox: outbox),
        sendThreadIds: outbox.sendThreadIds.sorted(),
        failedThreadIds: outbox.failedThreadIds.sorted(), draftIds: outbox.draftIds)
      #expect(
        actual == (try #require(testCase["expect"]).decode(Summary.self)), caseName(testCase))
    }
  }

  @Test func onlyInOutbox() throws {
    for testCase in try section("listed") {
      #expect(
        OutboxDrafts.onlyInOutbox(
          try #require(testCase["threadId"]?.stringValue),
          sentOrReceived: try #require(testCase["sentOrReceived"]?.intValue),
          outbox: try outbox(testCase)) == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func opening() throws {
    for testCase in try section("opening") {
      #expect(
        OutboxDrafts.outboxOpening(
          try #require(testCase["status"]?.stringValue),
          sentOrReceived: try #require(testCase["sentOrReceived"]?.intValue)
        ).rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func word() throws {
    for testCase in try section("word") {
      #expect(
        OutboxDrafts.scheduledWord(try #require(testCase["status"]?.stringValue)).rawValue
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
