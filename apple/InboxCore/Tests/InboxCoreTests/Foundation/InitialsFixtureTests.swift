import Foundation
import Testing

@testable import InboxCore

@Suite struct InitialsFixtureTests {
  @Test func initials() throws {
    let cases = try #require(try fixture("initials-fixtures.json")["initials"]?.arrayValue)
    #expect(!cases.isEmpty)
    for testCase in cases {
      let person = try #require(testCase["person"]).decode(InitialsPerson.self)
      #expect(Initials.initials(person) == testCase["expect"]?.stringValue, caseName(testCase))
      #expect(
        Initials.initials(person, single: true) == testCase["single"]?.stringValue,
        caseName(testCase))
    }
  }
}
