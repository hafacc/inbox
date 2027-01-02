import Foundation
import Testing

@testable import InboxCore

@Suite struct JoinKeyFixtureTests {
  @Test func keys() throws {
    let list = try #require(try fixture("join-key-fixtures.json")["keys"]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let messages = try #require(testCase["messages"]).decode([JoinKeyMessage].self)
      let hiddenSubject = try #require(testCase["hiddenSubject"]?.boolValue as Bool?)
      let expected = try #require(testCase["expect"]).decode(ThreadJoinKeys.self)
      #expect(
        JoinKeys.joinKeys(messages, hiddenSubject: hiddenSubject) == expected, caseName(testCase))
    }
  }
}
