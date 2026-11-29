import Foundation
import Testing

@testable import InboxCore

@Suite struct LinkFixtureTests {
  @Test func unwrap() throws {
    let cases = try fixture("link-fixtures.json")
    let unwrap = try #require(cases["unwrap"]?.arrayValue)
    #expect(!unwrap.isEmpty)
    for testCase in unwrap {
      let link = try #require(testCase["link"]?.stringValue)
      #expect(Links.unwrapLink(link) == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
