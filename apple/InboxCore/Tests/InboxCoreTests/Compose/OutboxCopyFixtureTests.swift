import Foundation
import Testing

@testable import InboxCore

@Suite struct OutboxCopyFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("outbox-copy-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  @Test func copyIds() throws {
    for testCase in try section("copyIds") {
      let expected = testCase["expect"]?.stringValue
      #expect(
        OutboxCopies.copyOutboxId(
          try #require(testCase["base"]?.stringValue),
          copy: try #require(testCase["copy"]?.intValue)) == expected,
        Comment(rawValue: expected ?? "?"))
    }
  }

  @Test func ids() throws {
    for testCase in try section("ids") {
      let id = try #require(testCase["id"]?.stringValue)
      let copy = testCase["copy"]?.intValue
      #expect(OutboxCopies.copyNumber(id) == copy, Comment(rawValue: id))
      #expect(OutboxCopies.isCopyId(id) == (copy != nil), Comment(rawValue: id))
      #expect(
        OutboxCopies.baseOutboxId(id) == testCase["base"]?.stringValue, Comment(rawValue: id))
    }
  }

  @Test func groups() throws {
    for testCase in try section("groups") {
      let ids = try #require(testCase["ids"]).decode([String].self)
      let base = try #require(testCase["base"]?.stringValue)
      #expect(
        OutboxCopies.sendGroup(ids, baseId: base) { id in id }
          == (try #require(testCase["group"]).decode([String].self)), caseName(testCase))
      #expect(
        OutboxCopies.nextCopyNumbers(
          ids, baseId: base, count: try #require(testCase["count"]?.intValue))
          == (try #require(testCase["next"]).decode([Int].self)), caseName(testCase))
    }
  }

  @Test func restored() throws {
    for testCase in try section("restored") {
      let copies = try #require(testCase["copies"]?.arrayValue).map { copy in
        OutboxCopies.CopyRecipients(
          id: try #require(copy["id"]?.stringValue),
          bcc: try #require(copy["bcc"]).decode([Mailbox].self))
      }
      #expect(
        OutboxCopies.restoredBcc(
          try #require(testCase["draftBcc"]).decode([Mailbox].self), copies)
          == (try #require(testCase["expect"]).decode([Mailbox].self)), caseName(testCase))
    }
  }

  @Test func bccHeaders() throws {
    for testCase in try section("bccHeaders") {
      #expect(
        try OutboxCopies.withBccHeader(
          try #require(testCase["message"]?.stringValue),
          try #require(testCase["bcc"]).decode([Mailbox].self))
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
