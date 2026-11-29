import Foundation
import Testing

@testable import InboxCore

@Suite struct SignOutFixtureTests {
  @Test func warning() throws {
    let cases = try fixture("sign-out-fixtures.json")
    for testCase in try fixtureCases(cases, "warning") {
      let warning = SignOut.signOutWarning(
        changes: try #require(testCase["changes"]?.intValue),
        drafts: try #require(testCase["drafts"]?.intValue))
      #expect(warning == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
