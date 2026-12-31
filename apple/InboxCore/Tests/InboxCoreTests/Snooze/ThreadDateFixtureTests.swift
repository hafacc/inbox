import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadDateFixtureTests {
  private struct ListedThread: Decodable, Equatable {
    let id: String
    let date: Int64
  }

  let cases: JSONValue

  init() throws {
    cases = try fixture("thread-date-fixtures.json")
  }

  @Test func dates() throws {
    let list = try #require(cases["dates"]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let messages = try #require(testCase["messages"]).decode([DatedMessage].self)
      let expected = try #require(testCase["expect"]).decode(ThreadListDates.self)
      #expect(ThreadDates.threadDates(messages) == expected, caseName(testCase))
    }
  }

  @Test func order() throws {
    let list = try #require(cases["order"]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let threads = try #require(testCase["threads"]).decode([ListedThread].self)
      let expected = try #require(testCase["expect"]).decode([ListedThread].self)
      let got = ThreadDates.newestThreadsFirst(threads, idOf: \.id, dateOf: \.date)
      #expect(got == expected, caseName(testCase))
    }
  }
}
