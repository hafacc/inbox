import Foundation
import Testing

@testable import InboxCore

@Suite struct GmailPaceFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("gmail-pace-fixtures.json")
  }

  @Test func usageLimit() throws {
    for testCase in try fixtureCases(cases, "usageLimit") {
      let status = try #require(testCase["status"]?.intValue)
      let reason = testCase["reason"]?.stringValue
      #expect(
        GmailPace.isUsageLimit(status: status, reason: reason) == testCase["limited"]?.boolValue,
        "\(status) \(reason ?? "null")")
    }
  }

  @Test func backoff() throws {
    for testCase in try fixtureCases(cases, "backoff") {
      let backoff = GmailPace.backoffMs(
        strike: try #require(testCase["strike"]?.intValue),
        retryAfterSeconds: testCase["retryAfter"]?.doubleValue,
        jitter: try #require(testCase["jitter"]?.doubleValue))
      #expect(backoff == testCase["ms"]?.int64Value, caseName(testCase))
    }
  }

  @Test func retry() throws {
    for testCase in try fixtureCases(cases, "retry") {
      let isRead = try #require(testCase["isRead"]?.boolValue as Bool?)
      let attempt = try #require(testCase["attempt"]?.intValue)
      #expect(
        GmailPace.retriesAfterLimit(isRead: isRead, attempt: attempt)
          == testCase["retry"]?.boolValue, "\(isRead) \(attempt)")
    }
  }

  @Test func savingHold() throws {
    for testCase in try fixtureCases(cases, "savingHold") {
      let pausedUntil = try #require(testCase["pausedUntil"]?.int64Value)
      #expect(GmailPace.savingHeldUntil(pausedUntil) == testCase["heldUntil"]?.int64Value)
    }
  }

  @Test func next() throws {
    for testCase in try fixtureCases(cases, "next") {
      let turn = GmailPace.nextCall(
        try #require(testCase["waiting"]).decode([WaitingCall].self),
        state: try #require(testCase["state"]).decode(PaceState.self),
        now: try #require(testCase["now"]?.int64Value))
      #expect(
        turn
          == PaceTurn(id: testCase["id"]?.stringValue, wakeAt: testCase["wakeAt"]?.int64Value),
        caseName(testCase))
    }
  }

  @Test func offline() throws {
    for testCase in try fixtureCases(cases, "offline") {
      let event = try #require(testCase["event"]).decode(ConnectionEvent.self)
      let offline = try #require(testCase["offline"]?.boolValue as Bool?)
      #expect(
        GmailPace.offlineAfter(offline, event: event) == testCase["expect"]?.boolValue,
        caseName(testCase))
    }
  }
}
