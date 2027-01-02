import Foundation
import Testing

@testable import InboxCore

/// runs `shared/testdata/encrypted-send-fixtures.json`: Bcc'd encrypted sends split the way web
/// and Android split them.
@Suite struct EncryptedSendFixtureTests {
  let fixtures: JSONValue

  init() throws {
    fixtures = try fixture("encrypted-send-fixtures.json")
  }

  private func cases(_ name: String) throws -> [JSONValue] {
    let section = try #require(fixtures[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  private func people(_ value: JSONValue?) throws -> [Mailbox] {
    try #require(value).decode([Mailbox].self)
  }

  @Test func plan() throws {
    for testCase in try cases("plan") {
      let input = try #require(testCase["input"])
      let actual = Pgp.planEncryptedSends(
        from: try #require(input["from"]?.stringValue), to: try people(input["to"]),
        cc: try people(input["cc"]), bcc: try people(input["bcc"]))
      let expected = try #require(testCase["expect"]?.arrayValue).map { entry in
        EncryptedSend(
          kind: try #require(EncryptedSendKind(rawValue: entry["kind"]?.stringValue ?? "")),
          to: try people(entry["to"]), cc: try people(entry["cc"]), bcc: try people(entry["bcc"]),
          encryptTo: try #require(entry["encryptTo"]).decode([String].self))
      }
      #expect(actual == expected, caseName(testCase))
    }
  }

  @Test func protect() throws {
    for testCase in try cases("protect") {
      let parts = try Pgp.protectedParts(
        try #require(testCase["mime"]?.stringValue),
        bccCopy: try #require(testCase["bccCopy"]?.boolValue as Bool?))
      let kind = Comment(rawValue: testCase["kind"]?.stringValue ?? "?")
      #expect(
        parts.outerHeaders == (try #require(testCase["outerHeaders"]).decode([String].self)), kind)
      #expect(parts.inner == testCase["inner"]?.stringValue, kind)
    }
  }
}
