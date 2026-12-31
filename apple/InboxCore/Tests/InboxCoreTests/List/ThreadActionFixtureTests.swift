import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadActionFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("thread-action-fixtures.json")
  }

  @Test func threadActions() throws {
    for testCase in try fixtureCases(cases, "cases") {
      let state = try #require(testCase["thread"]).decode(ThreadActionState.self)
      let want = try #require(testCase["expect"]).decode([ThreadAction].self)
      #expect(ViewFilterRules.threadActions(state) == want, caseName(testCase))
    }
  }

  @Test func threadActionPlaces() throws {
    for testCase in try fixtureCases(cases, "cases") {
      let actions = try #require(testCase["expect"]).decode([ThreadAction].self)
      let want = try #require(testCase["places"]).decode(ThreadActionPlaces.self)
      #expect(ViewFilterRules.threadActionPlaces(actions) == want, caseName(testCase))
    }
  }

  @Test func rowHoldActions() throws {
    for testCase in try fixtureCases(cases, "rows") {
      let actions = try #require(testCase["actions"]).decode([ThreadAction].self)
      let want = try #require(testCase["expect"]).decode([ThreadAction].self)
      #expect(ViewFilterRules.rowHoldActions(actions) == want, caseName(testCase))
    }
  }
}
