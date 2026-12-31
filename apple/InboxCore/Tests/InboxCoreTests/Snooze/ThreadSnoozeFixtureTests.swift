import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadSnoozeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("thread-snooze-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  private func doc(_ testCase: JSONValue) throws -> SnoozeDoc? {
    if let raw = testCase["doc"], !raw.isNull {
      return try raw.decode(SnoozeDoc.self)
    } else {
      return nil
    }
  }

  @Test func status() throws {
    for testCase in try section("status") {
      let status = ThreadSnooze.snoozeStatus(
        try doc(testCase), now: try #require(testCase["now"]?.int64Value),
        hasNewerMessage: try #require(testCase["hasNewerMessage"]?.boolValue as Bool?))
      #expect(status.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func sortDate() throws {
    for testCase in try section("sortDate") {
      let status = try #require(testCase["status"]?.stringValue.flatMap(SnoozeStatus.init))
      let date = ThreadSnooze.inboxSortDate(
        try #require(testCase["lastDate"]?.int64Value), try doc(testCase), status)
      #expect(date == testCase["expect"]?.int64Value, caseName(testCase))
    }
  }

  @Test func archivedElsewhere() throws {
    for testCase in try section("archivedElsewhere") {
      let archived = ThreadSnooze.snoozeArchivedElsewhere(
        try doc(testCase), gmailLabelIds: snoozeStrings(testCase["gmailLabelIds"]),
        gmailHistoryId: testCase["gmailHistoryId"]?.stringValue,
        now: try #require(testCase["now"]?.int64Value),
        hasLocalChange: try #require(testCase["hasLocalChange"]?.boolValue as Bool?))
      #expect(archived == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func newerMail() throws {
    for testCase in try section("newerMail") {
      let records = try #require(testCase["records"]).decode([ScannedRecord].self)
      let watermarks = try #require(testCase["watermarks"]).decode([String: String].self)
      let mail = ThreadSnooze.newerMail(records, watermarks: watermarks)
      #expect(mail.inInbox.sorted() == snoozeStrings(testCase["inInbox"]), caseName(testCase))
      #expect(
        mail.skippedInbox.sorted() == snoozeStrings(testCase["skippedInbox"]), caseName(testCase))
    }
  }
}
