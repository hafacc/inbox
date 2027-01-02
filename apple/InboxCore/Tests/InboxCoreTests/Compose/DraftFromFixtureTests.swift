import Foundation
import Testing

@testable import InboxCore

@Suite struct DraftFromFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("draft-from-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  @Test func header() {
    #expect(DraftFrom.header == cases["header"]?.stringValue)
  }

  @Test func mark() throws {
    for testCase in try section("mark") {
      let mime = try #require(testCase["mime"]?.stringValue)
      #expect(
        DraftFrom.withDraftFrom(mime) == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func read() throws {
    for testCase in try section("read") {
      let from = try #require(testCase["from"]?.stringValue)
      #expect(
        DraftFrom.draftFrom(from, marked: testCase["marked"]?.stringValue)
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
