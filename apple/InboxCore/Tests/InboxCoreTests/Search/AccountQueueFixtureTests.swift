import Foundation
import Testing

@testable import InboxCore

@Suite struct AccountQueueFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("account-queue-fixtures.json")
  }

  private func queue(_ testCase: JSONValue, _ key: String) throws -> [AccountChange] {
    try #require(testCase[key]).decode([AccountChange].self)
  }

  private func string(_ testCase: JSONValue, _ key: String) throws -> String {
    try #require(testCase[key]?.stringValue)
  }

  private func seq(_ testCase: JSONValue) throws -> Int {
    try #require(testCase["seq"]?.intValue)
  }

  @Test func localId() throws {
    for testCase in try fixtureCases(cases, "localId") {
      let id = try string(testCase, "id")
      #expect(AccountQueue.isLocalId(id) == testCase["expect"]?.boolValue, "\(id)")
    }
    #expect(AccountQueue.isLocalId(AccountQueue.newLocalId()))
  }

  @Test func enqueue() throws {
    for testCase in try fixtureCases(cases, "enqueue") {
      let added = try #require(testCase["add"]).decode([AccountChangeBody].self)
      let queued = added.reduce(try queue(testCase, "queue"), AccountQueue.enqueueAccount)
      #expect(queued == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func next() throws {
    for testCase in try fixtureCases(cases, "next") {
      #expect(
        AccountQueue.nextAccountChange(try queue(testCase, "queue"))?.seq
          == testCase["expect"]?.intValue, caseName(testCase))
    }
  }

  @Test func join() throws {
    for testCase in try fixtureCases(cases, "join") {
      let joined = AccountQueue.joinAccountQueues(
        stored: try queue(testCase, "stored"), early: try queue(testCase, "early"))
      #expect(joined == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func resolve() throws {
    for testCase in try fixtureCases(cases, "resolve") {
      let resolved = AccountQueue.resolveLocalId(
        try queue(testCase, "queue"), localId: try string(testCase, "localId"),
        gmailId: try string(testCase, "gmailId"))
      #expect(resolved == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func without() throws {
    for testCase in try fixtureCases(cases, "without") {
      let kept = AccountQueue.withoutLocalId(
        try queue(testCase, "queue"), localId: try string(testCase, "localId"))
      #expect(kept == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func labelMade() throws {
    for testCase in try fixtureCases(cases, "labelMade") {
      let made = AccountQueue.labelMade(
        try queue(testCase, "queue"), seq: try seq(testCase),
        gmailId: try string(testCase, "gmailId"))
      #expect(made == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func filterMade() throws {
    for testCase in try fixtureCases(cases, "filterMade") {
      let made = AccountQueue.filterMade(
        try queue(testCase, "queue"), seq: try seq(testCase),
        gmailId: try string(testCase, "gmailId"))
      #expect(made == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func refused() throws {
    for testCase in try fixtureCases(cases, "refused") {
      let kept = AccountQueue.changeRefused(try queue(testCase, "queue"), seq: try seq(testCase))
      #expect(kept == (try queue(testCase, "expect")), caseName(testCase))
    }
  }

  @Test func relabel() throws {
    for testCase in try fixtureCases(cases, "relabel") {
      let changes = try #require(testCase["changes"]).decode([ThreadLabelChange].self)
      let relabeled = AccountQueue.relabelChanges(
        changes, from: try string(testCase, "from"), to: testCase["to"]?.stringValue)
      #expect(
        relabeled == (try #require(testCase["expect"]).decode([ThreadLabelChange].self)),
        caseName(testCase))
      for index in try #require(testCase["same"]).decode([Int].self) {
        #expect(relabeled[index] == changes[index], caseName(testCase))
      }
    }
  }

  @Test func sendable() throws {
    for testCase in try fixtureCases(cases, "sendable") {
      let changes = try #require(testCase["changes"]).decode([ThreadLabelChange].self)
      #expect(
        AccountQueue.sendableChanges(changes).map(\.seq)
          == (try #require(testCase["expect"]).decode([Int].self)), caseName(testCase))
    }
  }

  @Test func labels() throws {
    for testCase in try fixtureCases(cases, "labels") {
      let shown = AccountQueue.labelsWithPending(
        try #require(testCase["labels"]).decode([QueueLabel].self),
        queue: try queue(testCase, "queue"))
      #expect(
        shown == (try #require(testCase["expect"]).decode([QueueLabel].self)), caseName(testCase))
    }
  }

  @Test func filters() throws {
    for testCase in try fixtureCases(cases, "filters") {
      let shown = AccountQueue.filtersWithPending(
        try #require(testCase["filters"]).decode([GmailFilter].self),
        queue: try queue(testCase, "queue"))
      #expect(
        shown == (try #require(testCase["expect"]).decode([GmailFilter].self)), caseName(testCase))
    }
  }

  @Test func unsynced() throws {
    for testCase in try fixtureCases(cases, "unsynced") {
      let count = AccountQueue.unsyncedChanges(
        try #require(testCase["threadChanges"]).decode([ThreadLabelChange].self),
        accountQueue: try queue(testCase, "queue"))
      #expect(count == testCase["expect"]?.intValue, caseName(testCase))
    }
  }
}
