import Foundation
import Testing

@testable import InboxCore

@Suite struct HistoryApplyFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("history-apply-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  /// a fixture's `{messageId: labels}`, in message id order (the order the fixtures list them in).
  private func savedMessages(_ raw: JSONValue?) throws -> [SavedThreadMessage] {
    let labels = try (raw ?? .object([:])).decode([String: [String]].self)
    return labels.keys.sorted().map { id in SavedThreadMessage(id: id, labelIds: labels[id] ?? []) }
  }

  private func byMessage(_ messages: [SavedThreadMessage]) -> [String: [String]] {
    Dictionary(uniqueKeysWithValues: messages.map { message in (message.id, message.labelIds) })
  }

  @Test func apply() throws {
    for testCase in try section("apply") {
      var saved: [String: [SavedThreadMessage]] = [:]
      for (threadId, messages) in testCase["saved"]?.objectValue ?? [:] {
        saved[threadId] = try savedMessages(messages)
      }
      let records = try #require(testCase["records"]).decode([HistoryRecord].self)
      let days = try #require(testCase["days"]?.intValue)
      let changes = HistoryApply.applyHistory(
        records, saved: { threadId in saved[threadId] }, days: days)
      let expected = try #require(testCase["expect"])
      #expect(
        changes.relabeled.mapValues(byMessage)
          == (try #require(expected["relabeled"]).decode([String: [String: [String]]].self)),
        caseName(testCase))
      #expect(
        changes.added == (try #require(expected["added"]).decode([String: [String]].self)),
        caseName(testCase))
      #expect(changes.removed == snoozeStrings(expected["removed"]), caseName(testCase))
      #expect(changes.fetch == snoozeStrings(expected["fetch"]), caseName(testCase))
      #expect(changes.touched == snoozeStrings(expected["touched"]), caseName(testCase))
      #expect(changes.check == snoozeStrings(expected["check"]), caseName(testCase))
    }
  }

  @Test func order() throws {
    for testCase in try section("order") {
      let records = try #require(testCase["records"]).decode([HistoryRecord].self)
      #expect(
        HistoryApply.readOrder(records, snoozeStrings(testCase["fetch"]))
          == snoozeStrings(testCase["expect"]),
        caseName(testCase))
    }
  }

  @Test func labels() throws {
    for testCase in try section("labels") {
      #expect(
        HistoryApply.threadLabels(try savedMessages(testCase["messages"]))
          == snoozeStrings(testCase["expect"]),
        caseName(testCase))
    }
  }
}
