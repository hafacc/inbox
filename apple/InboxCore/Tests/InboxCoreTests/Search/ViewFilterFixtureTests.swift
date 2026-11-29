import Foundation
import Testing

@testable import InboxCore

@Suite struct ViewFilterFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("view-filter-fixtures.json")
  }

  @Test func keeps() throws {
    let labels = try #require(cases["labels"]).decode([String: String].self)
    for testCase in try fixtureCases(cases, "keeps") {
      let view = try #require(testCase["view"]).decode(FilteredView.self)
      let thread = try #require(testCase["thread"]).decode(FilteredThread.self)
      let filter = ViewFilterRules.viewFilter(view) { name in labels[name] }
      #expect(
        ViewFilterRules.keepsThread(filter, thread) == testCase["expect"]?.boolValue,
        caseName(testCase))
    }
  }

  @Test func inboxAction() throws {
    for testCase in try fixtureCases(cases, "inboxAction") {
      let thread = try #require(testCase["thread"]).decode(FilteredThread.self)
      #expect(
        ViewFilterRules.inboxAction(thread)?.rawValue == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func inboxPlan() throws {
    for testCase in try fixtureCases(cases, "inboxPlan") {
      let threads = try (testCase["threads"]?.arrayValue ?? []).map { entry in
        (id: try #require(entry["id"]?.stringValue), thread: try entry.decode(FilteredThread.self))
      }
      #expect(
        ViewFilterRules.inboxPlan(threads)
          == (try #require(testCase["expect"]).decode(InboxPlan.self)),
        caseName(testCase))
    }
  }

  @Test func doneLeavesTheInboxButNotItsLabel() {
    let before = FilteredThread(labelIds: ["INBOX", "Label_1"], snoozed: false)
    let after = FilteredThread(labelIds: ["Label_1"], snoozed: false)
    #expect(
      ViewFilterRules.actionRemoves(
        ViewFilterRules.viewFilter(.inbox), before: before, after: after))
    #expect(
      !ViewFilterRules.actionRemoves(
        ViewFilterRules.viewFilter(.label(labelId: "Label_1")), before: before, after: after))
  }
}
