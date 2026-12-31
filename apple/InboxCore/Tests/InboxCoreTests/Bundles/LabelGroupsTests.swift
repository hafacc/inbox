import Foundation
import Testing

@testable import InboxCore

/// the checks of `groupByLabel` on its own from `shared/src/label-groups.spec.ts`.
@Suite struct LabelGroupsTests {
  private struct LabeledThread {
    let id: String
    let labels: [String]
  }

  private func thread(_ id: String, _ labels: String...) -> LabeledThread {
    LabeledThread(id: id, labels: labels)
  }

  private func grouped(_ threads: [LabeledThread], _ userLabelIds: [String]) -> [String] {
    LabelGroups.groupByLabel(threads, labelsOf: \.labels, userLabelIds: userLabelIds).map {
      entry in
      switch entry {
      case .thread(let thread):
        return thread.id
      case .group(let labelId, let threads):
        return "\(labelId)[\(threads.map(\.id).joined(separator: ","))]"
      }
    }
  }

  @Test func threeThreadsFoldWhereTheNewestWas() {
    let threads = [
      thread("a"), thread("b", "github"), thread("c"), thread("d", "github"),
      thread("e", "github", "INBOX"),
    ]
    #expect(grouped(threads, ["github"]) == ["a", "github[b,d,e]", "c"])
  }

  @Test func oneThreadStaysARowTwoFold() {
    #expect(grouped([thread("a", "receipts")], ["receipts"]) == ["a"])
    #expect(
      grouped([thread("a", "receipts"), thread("b", "receipts")], ["receipts"])
        == ["receipts[a,b]"])
  }

  @Test func aThreadJoinsTheLargerGroupTiesToTheEarlierLabel() {
    let threads = [
      thread("a", "family", "home"), thread("b", "home"), thread("c", "home"),
      thread("d", "family"), thread("f", "home"),
    ]
    #expect(grouped(threads, ["family", "home"]) == ["home[a,b,c,f]", "d"])
    let tied = [thread("a", "home", "family"), thread("b", "home"), thread("d", "family")]
    #expect(grouped(tied, ["family", "home"]) == ["family[a,d]", "b"])
  }

  @Test func aLabelLeftTooSmallGivesItsThreadsBack() {
    let threads = [
      thread("a", "big", "small"), thread("b", "big"), thread("c", "big", "small"),
      thread("d", "small"), thread("f", "big"),
    ]
    #expect(grouped(threads, ["big", "small"]) == ["big[a,b,c,f]", "d"])
  }

  @Test func systemLabelsNeverGroup() {
    let threads = [thread("a", "INBOX"), thread("b", "INBOX"), thread("c", "INBOX")]
    #expect(grouped(threads, ["github"]) == ["a", "b", "c"])
  }
}
