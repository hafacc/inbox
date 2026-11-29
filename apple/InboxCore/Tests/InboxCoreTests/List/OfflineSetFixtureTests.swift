import Foundation
import Testing

@testable import InboxCore

@Suite struct OfflineSetFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("offline-set-fixtures.json")
  }

  private func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
  }

  @Test func days() throws {
    for testCase in try fixtureCases(cases, "days") {
      #expect(
        OfflineSet.offlineDays(testCase["value"]?.doubleValue) == testCase["expect"]?.intValue,
        caseName(testCase))
    }
  }

  @Test func tier() throws {
    for testCase in try fixtureCases(cases, "tier") {
      let thread = try #require(testCase["thread"]).decode(OfflineSetThread.self)
      let tier = OfflineSet.offlineTier(
        thread, snoozed: testCase["snoozed"]?.boolValue ?? false,
        days: try #require(testCase["days"]?.intValue),
        now: try #require(testCase["now"]?.int64Value))
      #expect(tier?.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func plan() throws {
    for testCase in try fixtureCases(cases, "plan") {
      let threads = try #require(testCase["threads"]).decode([OfflineSetThread].self)
      let plan = OfflineSet.offlinePlan(
        threads, snoozed: Set(strings(testCase["snoozed"])),
        days: try #require(testCase["days"]?.intValue),
        now: try #require(testCase["now"]?.int64Value),
        cap: try #require(testCase["cap"]?.intValue),
        encryptedCap: try #require(testCase["encryptedCap"]?.intValue))
      #expect(
        plan == (try #require(testCase["expect"]).decode(OfflinePlan.self)), caseName(testCase))
    }
  }

  @Test func queries() throws {
    for testCase in try fixtureCases(cases, "queries") {
      let queries = OfflineSet.offlineQueries(days: try #require(testCase["days"]?.intValue))
      #expect(
        queries == (try #require(testCase["expect"]).decode([OfflineQuery].self)),
        caseName(testCase))
    }
  }

  @Test func eviction() throws {
    for testCase in try fixtureCases(cases, "eviction") {
      let usage = try (testCase["usage"]?.arrayValue ?? []).map { pair in
        let parts = try #require(pair.arrayValue)
        return (
          key: try #require(parts.first?.stringValue), usedAt: try #require(parts.last?.int64Value)
        )
      }
      #expect(
        OfflineSet.evictionKeys(usage, cap: try #require(testCase["cap"]?.intValue))
          == strings(testCase["expect"]), caseName(testCase))
    }
  }

  @Test func prune() throws {
    for testCase in try fixtureCases(cases, "prune") {
      let prefix = testCase["expiredPrefix"]?.stringValue
      let keys = OfflineSet.pruneKeys(
        strings(testCase["keys"]),
        usage: try #require(testCase["usage"]).decode([String: Int64].self),
        cap: try #require(testCase["cap"]?.intValue),
        expired: { key, _ in prefix.map { prefix in key.hasPrefix(prefix) } ?? false },
        kept: Set(strings(testCase["kept"])))
      #expect(keys == strings(testCase["expect"]), caseName(testCase))
    }
  }
}
