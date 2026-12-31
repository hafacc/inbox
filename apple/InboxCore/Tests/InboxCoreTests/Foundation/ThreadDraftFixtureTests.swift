import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadDraftFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("thread-draft-fixtures.json")
  }

  private struct Thread {
    let messages: [GmailThreadMessage]
    let local: [LocalThreadDraft]
    let outbox: Set<String>

    init(_ testCase: JSONValue) throws {
      messages = try #require(testCase["messages"]).decode([GmailThreadMessage].self)
      local = try #require(testCase["local"]).decode([LocalThreadDraft].self)
      outbox = Set(try testCase["outbox"]?.decode([String].self) ?? [])
    }
  }

  private func entry(_ value: JSONValue) throws -> ThreadEntry {
    let kind = try #require(value["kind"]?.stringValue)
    switch kind {
    case "message": return .message(id: try #require(value["id"]?.stringValue))
    case "draft": return .draft(id: try #require(value["id"]?.stringValue))
    case "scheduled":
      return .scheduled(id: value["id"]?.stringValue, localId: value["localId"]?.stringValue)
    default:
      return .local(
        localId: try #require(value["localId"]?.stringValue),
        sending: try #require(value["sending"]?.boolValue as Bool?))
    }
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  @Test func entries() throws {
    for testCase in try section("entries") {
      let thread = try Thread(testCase)
      let expected = try #require(testCase["expect"]?.arrayValue).map(entry)
      #expect(
        ThreadDrafts.threadEntries(thread.messages, local: thread.local, outbox: thread.outbox)
          == expected, caseName(testCase))
    }
  }

  @Test func snippet() throws {
    for testCase in try section("snippet") {
      let markdown = try #require(testCase["markdown"]?.stringValue)
      #expect(
        ThreadDrafts.draftSnippet(markdown) == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func opening() throws {
    for testCase in try section("opening") {
      #expect(
        ThreadDrafts.draftsOpening(
          inDrafts: try #require(testCase["inDrafts"]?.boolValue as Bool?),
          eventType: try #require(testCase["event"]?.stringValue),
          openBefore: testCase["openBefore"]?.stringValue,
          openAfter: testCase["openAfter"]?.stringValue) == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func held() throws {
    for testCase in try section("held") {
      let input = try testCase.decode(HeldDraftsInput.self)
      let expected = try #require(testCase["expect"]).decode([HeldDraftState].self)
      #expect(ThreadDrafts.heldDraftStates(input) == expected, caseName(testCase))
    }
  }

  @Test func hasDraft() throws {
    for testCase in try section("hasDraft") {
      let thread = try Thread(testCase)
      #expect(
        ThreadDrafts.hasDraft(thread.messages, local: thread.local, outbox: thread.outbox)
          == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func draftsList() throws {
    for testCase in try section("draftsList") {
      let thread = try Thread(testCase)
      #expect(
        ThreadDrafts.draftsListShows(thread.messages, local: thread.local, outbox: thread.outbox)
          == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func rowMark() throws {
    for testCase in try section("rowMark") {
      let thread = try Thread(testCase)
      let mark = ThreadDrafts.rowDraftMark(
        thread.messages, local: thread.local, outbox: thread.outbox,
        scheduled: testCase["scheduled"]?.boolValue ?? false,
        failed: testCase["failed"]?.boolValue ?? false)
      #expect(mark?.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
