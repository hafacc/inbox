import Foundation
import Testing

@testable import InboxCore

@Suite struct LabelNameFixtureTests {
  let cases: JSONValue
  let labels: [NamedLabel]

  init() throws {
    cases = try fixture("label-name-fixtures.json")
    labels = try #require(cases["labels"]).decode([NamedLabel].self)
  }

  @Test func sort() throws {
    let names = try #require(cases["sort"]?["names"]).decode([String].self)
    let expected = try #require(cases["sort"]?["expect"]).decode([String].self)
    #expect(LabelNames.sortLabels(names) { name in name } == expected)
  }

  @Test func parts() throws {
    for testCase in try fixtureCases(cases, "parts") {
      let name = try #require(testCase["name"]?.stringValue)
      #expect(LabelNames.parentName(name) == testCase["parent"]?.stringValue, "\(name)")
      #expect(LabelNames.leafName(name) == testCase["leaf"]?.stringValue, "\(name)")
    }
  }

  @Test func nested() throws {
    for testCase in try fixtureCases(cases, "nested") {
      let leaf = try #require(testCase["leaf"]?.stringValue)
      #expect(
        LabelNames.nestedName(parent: testCase["parent"]?.stringValue, leaf: leaf)
          == testCase["expect"]?.stringValue, "\(leaf)")
    }
  }

  @Test func renames() throws {
    for testCase in try fixtureCases(cases, "renames") {
      let renamed = LabelNames.renames(
        labels, id: try #require(testCase["id"]?.stringValue),
        newName: try #require(testCase["newName"]?.stringValue))
      #expect(
        renamed == (try #require(testCase["expect"]).decode([LabelRename].self)),
        caseName(testCase))
    }
  }

  @Test func named() throws {
    for testCase in try fixtureCases(cases, "named") {
      let text = try #require(testCase["text"]?.stringValue)
      #expect(
        LabelNames.labelNamed(labels, name: text)?.id == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func errors() throws {
    for testCase in try fixtureCases(cases, "errors") {
      let text = try #require(testCase["text"]?.stringValue)
      #expect(
        LabelNames.labelNameError(labels, name: text, exceptId: testCase["exceptId"]?.stringValue)
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
