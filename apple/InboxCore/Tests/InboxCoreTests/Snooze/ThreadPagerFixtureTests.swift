import Foundation
import Testing

@testable import InboxCore

@Suite struct ThreadPagerFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("thread-pager-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  /// bun's `toBeCloseTo` with its default of 2 digits.
  private func isClose(_ value: Double, _ expected: Double?) -> Bool {
    if let expected {
      return abs(value - expected) < 0.005
    } else {
      return false
    }
  }

  @Test func starts() throws {
    for testCase in try section("starts") {
      let starts = ThreadPager.pageStarts(
        try #require(testCase["x"]?.doubleValue),
        width: try #require(testCase["width"]?.doubleValue))
      #expect(starts == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func offset() throws {
    for testCase in try section("offset") {
      let offset = ThreadPager.pageOffset(
        try #require(testCase["dx"]?.doubleValue),
        hasPrevious: try #require(testCase["hasPrevious"]?.boolValue as Bool?),
        hasNext: try #require(testCase["hasNext"]?.boolValue as Bool?))
      #expect(isClose(offset, testCase["expect"]?.doubleValue), caseName(testCase))
    }
  }

  @Test func opacity() throws {
    for testCase in try section("opacity") {
      let opacity = ThreadPager.pageOpacity(
        try #require(testCase["distance"]?.doubleValue),
        width: try #require(testCase["width"]?.doubleValue))
      #expect(isClose(opacity, testCase["expect"]?.doubleValue), caseName(testCase))
    }
  }

  @Test func step() throws {
    for testCase in try section("step") {
      let step = ThreadPager.pageStep(
        try #require(testCase["dx"]?.doubleValue),
        width: try #require(testCase["width"]?.doubleValue),
        velocity: try #require(testCase["velocity"]?.doubleValue),
        hasPrevious: try #require(testCase["hasPrevious"]?.boolValue as Bool?),
        hasNext: try #require(testCase["hasNext"]?.boolValue as Bool?))
      #expect(step?.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
