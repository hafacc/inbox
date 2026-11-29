import Foundation
import Testing

@testable import InboxCore

@Suite struct ArrivalBundleFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("arrival-bundle-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  @Test func arrival() throws {
    for testCase in try section("cases") {
      let labels = try #require(testCase["labels"]).decode([String].self)
      let bundleOff = try #require(testCase["bundleOff"]).decode([String].self)
      let expected = try #require(testCase["expect"])
      #expect(
        ArrivalBundles.arrivalBundleLabels(labels, bundleOff: bundleOff)
          == (try #require(expected["labels"]).decode([String].self)),
        caseName(testCase))
      #expect(
        ArrivalBundles.bundledOnArrival(labels, bundleOff: bundleOff)
          == expected["bundled"]?.boolValue,
        caseName(testCase))
    }
  }

  @Test func wake() throws {
    for testCase in try section("wake") {
      let got = ArrivalBundles.bundledOnWake(
        try #require(testCase["labels"]).decode([String].self),
        pinned: try #require(testCase["pinned"]?.boolValue as Bool?),
        bundleLabelIds: try #require(testCase["bundleLabels"]).decode([String].self))
      #expect(got == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }
}
