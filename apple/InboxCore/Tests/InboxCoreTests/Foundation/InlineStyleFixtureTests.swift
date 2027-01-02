import Foundation
import Testing

@testable import InboxCore

@Suite struct InlineStyleFixtureTests {
  @Test func cases() throws {
    let cases = try #require(try fixture("inline-style-fixtures.json")["cases"]?.arrayValue)
    #expect(!cases.isEmpty)
    for testCase in cases {
      let text = try #require(testCase["in"]?.stringValue)
      let spans = InlineStyles.parseInlineStyles(text).map { span in
        JSONValue.array([
          .string(span.style.rawValue), .number(Double(span.start)), .number(Double(span.end)),
        ])
      }
      #expect(JSONValue.array(spans) == testCase["spans"], caseName(testCase))
      #expect(InlineStyles.plainText(text) == testCase["plain"]?.stringValue, caseName(testCase))
    }
  }

  @Test func adversarialLineParsesInLinearTime() {
    let text = String(repeating: "*a ", count: 20_000) + String(repeating: "b_ ", count: 20_000)
    let clock = ContinuousClock()
    let elapsed = clock.measure { _ = InlineStyles.parseInlineStyles(text) }
    #expect(elapsed < .seconds(2))
  }
}
