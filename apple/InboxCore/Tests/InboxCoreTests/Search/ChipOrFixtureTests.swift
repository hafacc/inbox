import Foundation
import Testing

@testable import InboxCore

@Suite struct ChipOrFixtureTests {
  @Test func type() throws {
    for testCase in try fixtureCases(fixture("chip-or-fixtures.json"), "type") {
      let tags = testCase["tags"]?.boolValue ?? false
      var chips = try testCase["chips"]?.decode([SearchChip].self) ?? []
      var spot = try testCase["spot"]?.decode(ChipSpot?.self) ?? nil
      for step in testCase["steps"]?.arrayValue ?? [] {
        let typed = ChipOr.typeFree(
          chips, spot: spot, text: try #require(step["text"]?.stringValue),
          cursor: step["cursor"]?.intValue, tags: tags)
        let expected = try #require(step["expect"])
        #expect(
          typed.chips == (try expected["chips"]?.decode([SearchChip].self)), caseName(testCase))
        #expect(typed.parsed.free == expected["free"]?.stringValue, caseName(testCase))
        #expect(typed.parsed.cursor == expected["cursor"]?.intValue, caseName(testCase))
        #expect(typed.spot == (try expected["spot"]?.decode(ChipSpot?.self)), caseName(testCase))
        chips = typed.chips
        spot = typed.spot
      }
    }
  }
}
