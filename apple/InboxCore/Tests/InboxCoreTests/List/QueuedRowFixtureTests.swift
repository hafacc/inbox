import Foundation
import Testing

@testable import InboxCore

@Suite struct QueuedRowFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("queued-row-fixtures.json")
  }

  private struct Row: QueuedRow, Hashable, Decodable {
    let id: String
    var labelIds: [String]
    var unread: Bool
    var extra = 0

    enum CodingKeys: String, CodingKey {
      case id, labelIds, unread
    }
  }

  private func change(add: [String] = [], remove: [String] = [], id: String = "c1")
    -> LabelChange
  {
    LabelChange(id: id, seq: 1, threadId: "t1", add: add, remove: remove)
  }

  @Test func withQueued() throws {
    let all = try fixtureCases(cases, "cases")
    #expect(!all.isEmpty)
    for testCase in all {
      let row = try #require(testCase["row"]).decode(Row.self)
      let queue = try #require(testCase["queue"]).decode([LabelChange].self)
      let want = try #require(testCase["expect"]).decode(Row.self)
      #expect(QueuedRows.withQueued(row, queue: queue) == want, caseName(testCase))
    }
  }

  @Test func unmovedRowComesBack() {
    let row = Row(id: "t1", labelIds: ["INBOX"], unread: false, extra: 1)
    #expect(QueuedRows.withQueued(row, queue: []) == row)
    #expect(QueuedRows.withQueued(row, queue: [change(add: ["INBOX"])]) == row)
    #expect(QueuedRows.withQueued(row, queue: [change(add: ["STARRED"])]).extra == 1)
  }

  @Test func tiesApplyById() {
    let row = Row(id: "t1", labelIds: ["INBOX"], unread: false)
    let queue = [change(remove: ["INBOX"], id: "b"), change(add: ["INBOX"], id: "a")]
    #expect(QueuedRows.withQueued(row, queue: queue).labelIds == [])
  }
}
