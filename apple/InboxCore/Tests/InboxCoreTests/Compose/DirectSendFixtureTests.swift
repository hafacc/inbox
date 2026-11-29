import Foundation
import Testing

@testable import InboxCore

@Suite struct DirectSendFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("direct-send-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  @Test func limitsAndClientFields() throws {
    #expect(DirectSend.directSendLateMs == cases["lateMs"]?.int64Value)
    #expect(DirectSend.directHandoverMaxMs == cases["handoverMaxMs"]?.int64Value)
    #expect(DirectSend.directSendTimeoutMs == cases["sendTimeoutMs"]?.int64Value)
    #expect(
      DirectSend.clientOutboxFields == (try #require(cases["clientFields"]).decode([String].self)))
  }

  @Test func decision() throws {
    for testCase in try section("decision") {
      let input = try #require(testCase["input"]).decode(DirectSendInput.self)
      #expect(
        DirectSend.directSendDecision(input).rawValue == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func route() throws {
    let sendAs = try #require(cases["sendAs"]).decode([SendAsAddress].self)
    let domain = try #require(cases["resendDomain"]?.stringValue)
    for testCase in try section("route") {
      #expect(
        DirectSend.isGmailRoute(
          try #require(testCase["from"]?.stringValue), sendAs: sendAs, resendDomain: domain)
          == (testCase["expect"]?.stringValue == "send"), caseName(testCase))
    }
  }

  @Test func sender() throws {
    for testCase in try section("sender") {
      let headers = try #require(testCase["headers"]).decode([HeaderLine].self)
      #expect(
        DirectSend.draftSender(headers) == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func failure() throws {
    for testCase in try section("failure") {
      let error = try #require(testCase["error"]).decode(GmailFailure?.self)
      #expect(
        DirectSend.directSendFailure(error).rawValue == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }
}
