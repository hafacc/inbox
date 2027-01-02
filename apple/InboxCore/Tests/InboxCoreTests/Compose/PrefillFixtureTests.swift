import Foundation
import Testing

@testable import InboxCore

@Suite struct PrefillFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("prefill-fixtures.json")
  }

  private func people(_ value: JSONValue?) throws -> [Mailbox] {
    try #require(value?.arrayValue).map { person in
      Mailbox(
        name: try #require(person["name"]?.stringValue),
        email: try #require(person["email"]?.stringValue))
    }
  }

  private func strings(_ value: JSONValue?) throws -> [String] {
    try #require(value?.arrayValue).map { try #require($0.stringValue) }
  }

  private func prefill(_ value: JSONValue?) throws -> ComposePrefill? {
    if let value, value != .null {
      return ComposePrefill(
        to: try people(value["to"]), cc: try people(value["cc"]), bcc: try people(value["bcc"]),
        subject: try #require(value["subject"]?.stringValue),
        body: try #require(value["body"]?.stringValue))
    } else {
      return nil
    }
  }

  @Test func mailto() throws {
    let section = try #require(cases["mailto"]?.arrayValue)
    #expect(!section.isEmpty)
    for testCase in section {
      let uri = try #require(testCase["uri"]?.stringValue)
      #expect(Prefill.mailto(uri) == (try prefill(testCase["expect"])), caseName(testCase))
    }
  }

  @Test func merge() throws {
    let section = try #require(cases["merge"]?.arrayValue)
    #expect(!section.isEmpty)
    for testCase in section {
      let fields = try #require(testCase["share"])
      let share = ComposePrefill(
        to: Prefill.addresses(try strings(fields["to"])),
        cc: Prefill.addresses(try strings(fields["cc"])),
        bcc: Prefill.addresses(try strings(fields["bcc"])),
        subject: try #require(fields["subject"]?.stringValue),
        body: try #require(fields["body"]?.stringValue))
      let link = testCase["link"]?.stringValue.flatMap(Prefill.mailto)
      #expect(Prefill.merge(link, share) == (try prefill(testCase["expect"])), caseName(testCase))
    }
  }
}
