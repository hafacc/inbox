import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadOpenFixtureTests {
  @Test func open() throws {
    let list = try #require(try fixture("thread-open-fixtures.json")["open"]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let messages = try #require(testCase["messages"]).decode([OpeningMessage].self)
      let expected = try #require(testCase["expect"]).decode(ThreadOpenState.self)
      #expect(ThreadOpen.threadOpenState(messages) == expected, caseName(testCase))
    }
  }

  @Test func collapse() throws {
    let list = try #require(try fixture("thread-open-fixtures.json")["collapse"]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let messages = try #require(testCase["messages"]).decode([OpeningMessage].self)
      let expected = try #require(testCase["expect"]).decode([[String]].self)
      let runs = ThreadOpen.olderRuns(messages)
      #expect(runs == expected, caseName(testCase))
      if let scrollTo = ThreadOpen.threadOpenState(messages).scrollTo {
        #expect(!runs.joined().contains(scrollTo), caseName(testCase))
      }
    }
  }

  private struct FoldItem: Decodable, Equatable {
    let id: String
    let message: Bool
  }

  @Test func fold() throws {
    let list = try #require(try fixture("thread-open-fixtures.json")["fold"]?.arrayValue)
    #expect(!list.isEmpty)
    for testCase in list {
      let items = try #require(testCase["items"]).decode([FoldItem].self)
      let runs = try #require(testCase["runs"]).decode([[String]].self)
      let expected = try #require(testCase["expect"]?.arrayValue)
      let rows = ThreadOpen.foldOlder(
        items, messageId: { item in item.message ? item.id : nil }, runs: runs
      ).map { row -> JSONValue in
        switch row {
        case .item(let item): .object(["item": .string(item.id)])
        case .older(let ids): .object(["older": .array(ids.map(JSONValue.string))])
        }
      }
      #expect(rows == expected, caseName(testCase))
    }
  }
}
