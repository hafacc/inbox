import Foundation
import Testing

@testable import InboxCore

@Suite struct OfflineDraftFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("offline-draft-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  // `{threadId: {messageId: [labels]}}`, keys sorted: no fixture names a message in two threads,
  // so the order JavaScript's `Object.entries` gives changes no answer.
  private func saved(_ value: JSONValue?) throws -> [SavedDraftMessage] {
    let threads = try #require(value).decode([String: [String: [String]]].self)
    return OfflineDrafts.savedDraftMessages(
      threads.keys.sorted().map { threadId in
        let messages = threads[threadId] ?? [:]
        return (
          threadId,
          messages.keys.sorted().map { messageId in
            (messageId, messages[messageId] ?? [])
          }
        )
      })
  }

  private func input(_ testCase: JSONValue) throws -> OfflineDraftsInput {
    OfflineDraftsInput(
      saved: try saved(testCase["saved"]),
      refs: try testCase["refs"]?.decode([GmailDraftRef].self) ?? [],
      docs: try testCase["docs"]?.decode([OutboxDraftDoc].self) ?? [],
      sending: try testCase["sending"]?.decode([SendingDraft].self) ?? [],
      sent: try testCase["sent"]?.decode([GmailDraftRef].self) ?? [],
      local: try testCase["local"]?.decode([OfflineLocalDraft].self) ?? [])
  }

  @Test func listing() throws {
    for testCase in try section("listing") {
      let saved = try saved(testCase["saved"])
      let known = try #require(testCase["known"]).decode(SavedDraftRefs.self)
      let wanted = try #require(testCase["wanted"]?.boolValue as Bool?)
      #expect(
        OfflineDrafts.draftsListingWanted(saved, known: known) == wanted, caseName(testCase))
      let after =
        wanted
        ? OfflineDrafts.afterDraftsListing(
          try #require(testCase["listed"]).decode([GmailDraftRef].self), saved: saved)
        : known
      #expect(
        after == (try #require(testCase["after"]).decode(SavedDraftRefs.self)),
        caseName(testCase))
    }
  }

  @Test func sent() throws {
    for testCase in try section("sent") {
      #expect(
        OfflineDrafts.sentDrafts(
          try #require(testCase["previous"]).decode([GmailDraftRef].self),
          docs: try #require(testCase["docs"]).decode([OutboxDraftDoc].self),
          known: try #require(testCase["known"]).decode([GmailDraftRef].self),
          saved: try saved(testCase["saved"]))
          == (try #require(testCase["expect"]).decode([GmailDraftRef].self)), caseName(testCase))
    }
  }

  @Test func threads() throws {
    for testCase in try section("threads") {
      let input = try input(testCase)
      #expect(
        OfflineDrafts.offlineDraftThreads(input)
          == (try #require(testCase["expect"]).decode([String].self)), caseName(testCase))
      #expect(
        OfflineDrafts.localOnlyDrafts(input)
          == (try #require(testCase["expectLocal"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func open() throws {
    for testCase in try section("open") {
      let target = try #require(testCase["target"])
      #expect(
        OfflineDrafts.offlineDraftOf(
          try input(testCase), messageId: target["messageId"]?.stringValue,
          threadIds: try target["threadIds"]?.decode([String].self) ?? [])
          == (try #require(testCase["expect"]).decode(GmailDraftRef?.self)), caseName(testCase))
    }
  }

  @Test func editable() throws {
    for testCase in try section("editable") {
      #expect(
        OfflineDrafts.offlineEditable(
          try #require(testCase["parts"]).decode(OfflineDraftParts.self))
          == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }
}
