import Foundation
import Testing

@testable import InboxCore

/// `snooze-stats-wire.spec.ts`, which has no fixture file.
@Suite struct SnoozeStatsWireTests {
  @Test func globalPickCounts() {
    let counts = SnoozeStatsWire.globalPickCounts(
      .object(["none": .number(4), "1": .number(7), "20": .number(2), "key": .string("1")]))
    #expect(counts.count == 21)
    #expect(counts[0] == 4)
    #expect(counts[1] == 7)
    #expect(counts[2] == 0)
    #expect(counts[20] == 2)
    #expect(SnoozeStatsWire.globalPickCounts(nil) == Array(repeating: 0, count: 21))
  }

  @Test func scaledCountsRankAsTheirBlock() throws {
    let at = WallClock(timeZone: newYork).make(2026, 8, 22, 10, 0)
    let day: Int64 = 86_400_000
    var block = SnoozeSuggest.emptyPartition("d")
    block = SnoozeSuggest.commit(block, at, at + day, .custom, timeZone: newYork).next
    block = SnoozeSuggest.commit(block, at + day, at + 3 * day, .custom, timeZone: newYork).next
    block =
      SnoozeSuggest.commit(block, at + 2 * day, at + 40 * day, .custom, timeZone: newYork)
      .next
    let deltas = SnoozeStatsWire.voteDeltas(SnoozeSuggest.emptyPartition("d"), block)
    let shared = SnoozeStatsWire.sharedFromWire(
      .object([
        SnoozeStatsWire.sharedSetsField: .object(deltas.sets.mapValues(JSONValue.number)),
        "tod": .object(deltas.tod.mapValues(JSONValue.number)),
      ]))
    let now = at + 30 * day
    func strip(_ rows: [SnoozeRow]) -> [String] {
      rows.map { row in "\(row.keyId) \(row.time) \(String(format: "%.9f", row.score))" }
    }
    #expect(
      strip(SnoozeSuggest.rankDeep([shared], now, timeZone: newYork))
        == strip(SnoozeSuggest.rankDeep([block], now, timeZone: newYork)))
  }

  @Test func dropsNonPositiveAndMalformed() {
    let shared = SnoozeStatsWire.sharedFromWire(
      .object([
        SnoozeStatsWire.sharedSetsField: .object([
          "D0@0900": .number(2), "D0@1000": .number(0), "D0@1100": .number(-1),
          "bogus": .number(3),
        ]),
        "tod": .object(["0900": .number(1), "0901": .number(1)]),
      ]))
    #expect(Array(shared.sets.keys) == ["D0@0900"])
    #expect(Array(shared.tod.keys) == ["0900"])
    let legacy = SnoozeStatsWire.sharedFromWire(
      .object(["sets": .object(["D0@0900": .number(2)])]))
    #expect(legacy.sets.isEmpty)
  }
}
