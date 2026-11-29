import Foundation
import Testing

@testable import InboxCore

@Suite struct HeldPlaceFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("held-place-fixtures.json")
  }

  private func places(_ raw: JSONValue?) throws -> HeldPlaces {
    let raw = try #require(raw)
    return HeldPlaces(
      threads: try #require(raw["threads"]).decode([String: ThreadPlace].self),
      bundles: try #require(raw["bundles"]).decode([String: Int64].self),
      pins: try raw["pins"]?.decode([String: Bool].self) ?? [:])
  }

  @Test func hold() throws {
    for testCase in try fixtureCases(cases, "hold") {
      let held = try places(testCase["held"])
      let next = held.holding(
        try places(testCase["open"]), release: testCase["release"]?.boolValue ?? true)
      #expect(next == (try places(testCase["expect"])), caseName(testCase))
      #expect((next == held) == testCase["same"]?.boolValue, caseName(testCase))
    }
  }

  @Test func pinHeld() throws {
    for testCase in try fixtureCases(cases, "pinHeld") {
      let focusBy = testCase["focusBy"]?.stringValue.flatMap(FocusSource.init(rawValue:))
      #expect(
        HeldPlaces.pinHeldFocus(testCase["focus"]?.stringValue, focusBy: focusBy)
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
