import Foundation
import Testing

@testable import InboxCore

@Suite struct FilterFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("filter-fixtures.json")
  }

  @Test func rowError() throws {
    for testCase in try fixtureCases(cases, "rowError") {
      let row = try #require(testCase["row"]).decode(FilterRow.self)
      #expect(Filters.rowError(row) == testCase["expect"]?.stringValue, "\(row)")
    }
  }

  @Test func size() throws {
    for testCase in try fixtureCases(cases, "size") {
      let value = try #require(testCase["value"]?.stringValue)
      #expect(Filters.parseSize(value) == testCase["bytes"]?.intValue, "\(value)")
    }
  }

  @Test func build() throws {
    for testCase in try fixtureCases(cases, "build") {
      let conditions = try #require(testCase["conditions"]).decode(FilterConditions.self)
      let expected = try #require(testCase["expect"]).decode(GmailFilterCriteria.self)
      #expect(Filters.conditionsToCriteria(conditions) == expected, caseName(testCase))
    }
  }

  @Test func parse() throws {
    for testCase in try fixtureCases(cases, "parse") {
      let criteria = try #require(testCase["criteria"]).decode(GmailFilterCriteria.self)
      let expected = try #require(testCase["expect"]).decode(FilterConditions.self)
      #expect(Filters.criteriaToConditions(criteria) == expected, caseName(testCase))
    }
  }

  @Test func search() throws {
    for testCase in try fixtureCases(cases, "search") {
      let criteria = try #require(testCase["criteria"]).decode(GmailFilterCriteria.self)
      #expect(Filters.criteriaToSearch(criteria) == testCase["expect"]?.stringValue)
    }
  }

  @Test func actions() throws {
    for testCase in try fixtureCases(cases, "actions") {
      let gmail = try #require(testCase["gmail"]).decode(GmailFilterAction.self)
      let actions = try #require(testCase["actions"]).decode(FilterActions.self)
      #expect(Filters.actionFromGmail(gmail) == actions, caseName(testCase))
      #expect(
        Filters.actionToGmail(actions)
          == (try #require(testCase["toGmail"]).decode(GmailFilterAction.self)),
        caseName(testCase))
      #expect(
        Filters.labelChanges(actions)
          == (try #require(testCase["existing"]).decode(FilterLabelChanges.self)),
        caseName(testCase))
    }
  }

  @Test func whole() throws {
    for testCase in try fixtureCases(cases, "whole") {
      let editor = FilterEditor(
        conditions: try #require(testCase["conditions"]).decode(FilterConditions.self),
        actions: try #require(testCase["actions"]).decode(FilterActions.self))
      #expect(Filters.filterIsWhole(editor) == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func builtFiltersLoadBack() throws {
    for testCase in try fixtureCases(cases, "build") {
      let conditions = try #require(testCase["conditions"]).decode(FilterConditions.self)
      let loaded = Filters.criteriaToConditions(Filters.conditionsToCriteria(conditions))
      guard case .rows = loaded else {
        Issue.record("\(loaded) is not rows")
        continue
      }
      #expect(
        Filters.criteriaToConditions(Filters.conditionsToCriteria(loaded)) == loaded,
        caseName(testCase))
    }
  }
}
