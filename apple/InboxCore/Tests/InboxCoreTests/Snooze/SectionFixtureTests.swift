import Foundation
import Testing

@testable import InboxCore

@Suite struct SectionFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("section-fixtures.json")
  }

  private func check(
    _ name: String, _ head: (Int64, Int64) -> SectionHead
  ) throws {
    let list = try #require(cases[name]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let date = try snoozeLocal(testCase["date"]?.stringValue)
      let now = try snoozeLocal(testCase["now"]?.stringValue)
      let fallback =
        "\(testCase["date"]?.stringValue ?? "") at \(testCase["now"]?.stringValue ?? "")"
      let label = "\(name): \(testCase["name"]?.stringValue ?? fallback)"
      let expected = SectionHead(
        key: try #require(testCase["key"]?.stringValue),
        title: try #require(testCase["title"]?.stringValue))
      #expect(head(date, now) == expected, Comment(rawValue: label))
    }
  }

  @Test func past() throws {
    try check("past") { date, now in Sections.pastSection(date, now: now, timeZone: newYork) }
  }

  @Test func future() throws {
    try check("future") { date, now in Sections.futureSection(date, now: now, timeZone: newYork) }
  }
}
