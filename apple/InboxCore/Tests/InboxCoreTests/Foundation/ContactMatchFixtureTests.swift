import Foundation
import Testing

@testable import InboxCore

@Suite struct ContactMatchFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("contact-match-fixtures.json")
  }

  @Test func merge() throws {
    let merge = try #require(cases["merge"]?.arrayValue)
    #expect(!merge.isEmpty)
    for testCase in merge {
      let entries = try #require(testCase["entries"]).decode([BookEntry].self)
      let expected = try #require(testCase["expect"]).decode([BookEntry].self)
      #expect(ContactMatch.mergeBook(entries) == expected, caseName(testCase))
    }
  }

  @Test func words() throws {
    let words = try #require(cases["words"]?.arrayValue)
    #expect(!words.isEmpty)
    for testCase in words {
      let text = try #require(testCase["text"]?.stringValue)
      let expected = try #require(testCase["expect"]).decode([String].self)
      #expect(ContactMatch.contactWords(text) == expected, Comment(rawValue: text))
    }
  }

  @Test func search() throws {
    let book = try #require(cases["book"]).decode([BookEntry].self)
    let search = try #require(cases["search"]?.arrayValue)
    #expect(!search.isEmpty)
    for testCase in search {
      let query = try #require(testCase["query"]?.stringValue)
      let exclude = try testCase["exclude"]?.decode([String].self) ?? []
      let limit = testCase["limit"]?.intValue ?? 6
      let expected = try #require(testCase["expect"]).decode([String].self)
      let found = ContactMatch.searchContacts(book, query: query, exclude: exclude, limit: limit)
      #expect(found.map(\.email) == expected, caseName(testCase))
    }
  }
}
