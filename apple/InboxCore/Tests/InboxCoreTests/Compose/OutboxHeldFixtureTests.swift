import Foundation
import Testing

@testable import InboxCore

@Suite struct OutboxHeldFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("outbox-held-fixtures.json")
  }

  @Test func heldSendIds() throws {
    let section = try #require(cases["cases"]?.arrayValue)
    #expect(!section.isEmpty)
    for testCase in section {
      #expect(
        OutboxHeld.heldSendIds(
          try #require(testCase["sends"]).decode([QueuedSend].self),
          docIds: try #require(testCase["docIds"]).decode([String].self))
          == (try #require(testCase["expect"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func goneSendDrafts() throws {
    let section = try #require(cases["gone"]?.arrayValue)
    #expect(!section.isEmpty)
    for testCase in section {
      #expect(
        OutboxHeld.goneSendDrafts(
          try #require(testCase["drafts"]).decode([KeptSendDraft].self),
          docIds: try #require(testCase["docIds"]).decode([String].self),
          unheard: try #require(testCase["unheard"]).decode(Set<String>.self))
          == (try #require(testCase["expect"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func status() {
    #expect(OutboxHeld.heldSendStatus == cases["status"]?.stringValue)
  }
}
