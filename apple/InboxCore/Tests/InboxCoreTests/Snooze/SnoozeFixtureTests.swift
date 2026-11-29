import Foundation
import Testing

@testable import InboxCore

@Suite struct SnoozeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("snooze-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  @Test func extract() throws {
    for testCase in try section("extract") {
      let keys = SnoozeSuggest.extractKeys(
        try snoozeLocal(testCase["at"]?.stringValue),
        try snoozeLocal(testCase["target"]?.stringValue),
        timeZone: newYork
      ).sorted(by: JavaScriptText.precedes)
      #expect(keys == snoozeStrings(testCase["keys"]), caseName(testCase))
      #expect(
        (keys.isEmpty ? nil : SnoozeSuggest.canonicalSetId(keys)) == testCase["setId"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func quickCredit() throws {
    for testCase in try section("quickCredit") {
      let at = try snoozeLocal(testCase["at"]?.stringValue)
      let target = try snoozeLocal(testCase["target"]?.stringValue)
      let source = try #require(testCase["source"]?.stringValue.flatMap(SnoozeSource.init))
      let pickedKey = testCase["pickedKey"]?.stringValue
      let slot = testCase["slot"]?.stringValue
      #expect(
        SnoozeSuggest.quickTimeSlot(at, target, source, pickedKey, timeZone: newYork) == slot,
        caseName(testCase))
      let next = SnoozeSuggest.commit(
        SnoozeSuggest.emptyPartition("a"), at, target, source, pickedKey, timeZone: newYork
      ).next
      #expect(Array(next.tod.keys) == (slot.map { value in [value] } ?? []), caseName(testCase))
    }
  }

  @Test func resolve() throws {
    for testCase in try section("resolve") {
      let epoch = SnoozeSuggest.resolveKey(
        try #require(testCase["key"]?.stringValue), try snoozeLocal(testCase["now"]?.stringValue),
        timeZone: newYork)
      let expected = try testCase["epochLocal"]?.stringValue.map { iso in try snoozeLocal(iso) }
      #expect(epoch == expected, caseName(testCase))
    }
  }

  @Test func labelDist() throws {
    for testCase in try section("labelDist") {
      let key = try #require(testCase["key"]?.stringValue)
      let dateRule = String(key.split(whereSeparator: { character in "@_".contains(character) })[0])
      let now = try snoozeLocal(testCase["now"]?.stringValue)
      let resolved = try snoozeLocal(testCase["resolvedLocal"]?.stringValue)
      #expect(
        SnoozeSuggest.resolveKey(key, now, timeZone: newYork) == resolved, caseName(testCase))
      let info = SnoozeSuggest.dayPhraseOf(dateRule, resolved, now, timeZone: newYork)
      #expect(info.phrase.rawValue == testCase["phrase"]?.stringValue, caseName(testCase))
      #expect(info.dist == testCase["dist"]?.intValue, caseName(testCase))
      #expect(info.weekday == testCase["weekday"]?.intValue, caseName(testCase))
      if let region = testCase["region"]?.stringValue {
        let local = WallClock(timeZone: newYork).fields(resolved)
        let minutes = (local.hour * 60 + local.minute - 300 + 1440) % 1440
        #expect(SnoozeSuggest.bucketOf(minutes).rawValue == region, caseName(testCase))
      }
    }
  }

  @Test func labelOffset() throws {
    for testCase in try section("labelOffset") {
      let key = try #require(testCase["key"]?.stringValue)
      let now = try snoozeLocal(testCase["now"]?.stringValue)
      let epoch = try #require(SnoozeSuggest.resolveKey(key, now, timeZone: newYork))
      #expect(
        epoch == (try snoozeLocal(testCase["resolvedLocal"]?.stringValue)), caseName(testCase))
      let prefix =
        testCase["phrase"]?.stringValue == "littleWhile" ? "In a little while (" : "Much later ("
      #expect(
        SnoozeSuggest.labelFor(key, epoch, now, timeZone: newYork).hasPrefix(prefix),
        caseName(testCase))
    }
  }

  @Test func label() throws {
    for testCase in try section("label") {
      let key = try #require(testCase["key"]?.stringValue)
      let now = try snoozeLocal(testCase["now"]?.stringValue)
      let epoch = try #require(SnoozeSuggest.resolveKey(key, now, timeZone: newYork))
      #expect(
        epoch == (try snoozeLocal(testCase["resolvedLocal"]?.stringValue)), caseName(testCase))
      #expect(
        SnoozeSuggest.labelFor(key, epoch, now, timeZone: newYork)
          == testCase["text"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func quickTimes() throws {
    for testCase in try section("quickTimes") {
      let partitions = (testCase["partitions"]?.arrayValue ?? []).enumerated().map { index, tod in
        SnoozeDevicePartition(deviceId: "p\(index)", tod: snoozeCounters(tod))
      }
      let got = SnoozeSuggest.quickTimes(
        partitions, try snoozeLocal(testCase["now"]?.stringValue)
      ).map(\.clockMinutes)
      #expect(
        got == (testCase["expect"]?.arrayValue ?? []).compactMap(\.intValue), caseName(testCase))
    }
  }

  @Test func rank() throws {
    for testCase in try section("rank") {
      let partitions = snoozePartitions(testCase)
      let now = try snoozeLocal(testCase["now"]?.stringValue)
      let expected = snoozeStrings(testCase["expectKeys"])
      #expect(
        SnoozeSuggest.rank(partitions, now, timeZone: newYork).map(\.keyId) == expected,
        caseName(testCase))
      let deep = SnoozeSuggest.rankDeep(partitions, now, timeZone: newYork)
      #expect(SnoozeSuggest.shownRows(deep).map(\.keyId) == expected, caseName(testCase))
    }
  }

  @Test func rankDeep() throws {
    for testCase in try section("rankDeep") {
      let partitions = snoozePartitions(testCase)
      let now = try snoozeLocal(testCase["now"]?.stringValue)
      let deep = SnoozeSuggest.rankDeep(partitions, now, timeZone: newYork)
      #expect(deep.map(\.keyId) == snoozeStrings(testCase["expectKeys"]), caseName(testCase))
      let shown = snoozeStrings(testCase["expectShownKeys"])
      #expect(SnoozeSuggest.shownRows(deep).map(\.keyId) == shown, caseName(testCase))
      #expect(
        SnoozeSuggest.rank(partitions, now, timeZone: newYork).map(\.keyId) == shown,
        caseName(testCase))
    }
  }

  @Test func pickLog() throws {
    for testCase in try section("pickLog") {
      let deep = SnoozeSuggest.rankDeep(
        snoozePartitions(testCase), try snoozeLocal(testCase["now"]?.stringValue),
        timeZone: newYork)
      #expect(
        SnoozeSuggest.pickLogKey(deep, try snoozeLocal(testCase["target"]?.stringValue))
          == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func commit() throws {
    for testCase in try section("commit") {
      let before = snoozePartition("a", testCase["partition"])
      let source = try #require(testCase["source"]?.stringValue.flatMap(SnoozeSource.init))
      let result = SnoozeSuggest.commit(
        before, try snoozeLocal(testCase["at"]?.stringValue),
        try snoozeLocal(testCase["target"]?.stringValue), source,
        testCase["pickedKey"]?.stringValue, timeZone: newYork)
      expectCounters(result.next.sets, snoozeCounters(testCase["expect"]?["sets"]), testCase)
      expectCounters(result.next.tod, snoozeCounters(testCase["expect"]?["tod"]), testCase)
      #expect(
        SnoozeSuggest.undoCommit(result.next, result.undoSnapshot) == before, caseName(testCase))
    }
  }

  private func expectCounters(
    _ got: [String: SnoozeSetEntry], _ want: [String: SnoozeSetEntry], _ testCase: JSONValue
  ) {
    #expect(Set(got.keys) == Set(want.keys), caseName(testCase))
    for (id, entry) in want {
      #expect(got[id]?.bumpedAt == entry.bumpedAt, caseName(testCase))
      let count = got[id]?.count ?? .nan
      #expect(abs(count - entry.count) <= 1e-9 * max(1, entry.count), "\(caseName(testCase)) \(id)")
    }
  }
}
