import Foundation
import Testing

@testable import InboxCore

@Suite struct BackStackFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("back-stack-fixtures.json")
  }

  private func layer(_ value: JSONValue?) throws -> BackLayer {
    try #require(BackLayer(rawValue: value?.stringValue ?? ""))
  }

  private func event(_ raw: JSONValue) throws -> BackEvent {
    switch raw["type"]?.stringValue {
    case "open": return .open(try layer(raw["layer"]))
    case "close": return .close(try layer(raw["layer"]))
    case "view": return .view(try #require(raw["view"]?.stringValue))
    default: return .back
    }
  }

  private func effect(_ raw: JSONValue?) throws -> BackEffect? {
    switch raw?["kind"]?.stringValue {
    case nil: return nil
    case "close": return .close(try layer(raw?["layer"]))
    case "view": return .view(try #require(raw?["view"]?.stringValue))
    default: return .leave
    }
  }

  @Test func backStep() throws {
    for testCase in try fixtureCases(cases, "backStep") {
      var stack = BackStack.start(try #require(testCase["start"]?.stringValue))
      for step in testCase["steps"]?.arrayValue ?? [] {
        let next = stack.step(try event(try #require(step["event"])))
        #expect(next.effect == (try effect(step["effect"])), caseName(testCase))
        stack = next.stack
      }
      let want = try #require(testCase["stack"])
      let views = (want["views"]?.arrayValue ?? []).compactMap(\.stringValue)
      let layers = try (want["layers"]?.arrayValue ?? []).map { value in try layer(value) }
      #expect(stack == BackStack(views: views, layers: layers), caseName(testCase))
    }
  }

  @Test func viewStep() throws {
    for testCase in try fixtureCases(cases, "viewStep") {
      let step = BackStack.viewStep(
        previous: testCase["previous"]?.stringValue,
        current: try #require(testCase["current"]?.stringValue),
        next: try #require(testCase["next"]?.stringValue))
      #expect(step.rawValue == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }
}
