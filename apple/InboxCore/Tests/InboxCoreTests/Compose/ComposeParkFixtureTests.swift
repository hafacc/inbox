import Foundation
import Testing

@testable import InboxCore

@Suite struct ComposeParkFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("compose-park-fixtures.json")
  }

  @Test func title() throws {
    let section = try #require(cases["title"]?.arrayValue)
    #expect(!section.isEmpty)
    for testCase in section {
      let kind = try #require(testCase["kind"]?.stringValue.flatMap(ParkKind.init(rawValue:)))
      #expect(
        ComposePark.parkTitle(try #require(testCase["subject"]?.stringValue), kind: kind)
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func release() throws {
    let section = try #require(cases["release"]?.arrayValue)
    #expect(!section.isEmpty)
    for testCase in section {
      #expect(
        ComposePark.parksOnRelease(
          dragged: try #require(testCase["dragged"]?.doubleValue),
          velocity: try #require(testCase["velocity"]?.doubleValue))
          == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }
}
