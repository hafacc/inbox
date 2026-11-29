import Foundation
import Testing

@testable import InboxCore

@Suite struct MarkdownSpanFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("markdown-span-fixtures.json")
  }

  @Test func spans() throws {
    let spans = try #require(cases["spans"]?.arrayValue)
    #expect(!spans.isEmpty)
    for testCase in spans {
      let text = try #require(testCase["text"]?.stringValue)
      let found = MarkdownSpans.markdownSpans(text).map { span in
        JSONValue.array([
          .number(Double(span.start)), .number(Double(span.end)), .string(span.kind.rawValue),
        ])
      }
      #expect(JSONValue.array(found) == testCase["spans"], caseName(testCase))
    }
  }

  @Test func wrap() throws {
    let wrap = try #require(cases["wrap"]?.arrayValue)
    #expect(!wrap.isEmpty)
    for testCase in wrap {
      let text = try #require(testCase["text"]?.stringValue)
      let start = try #require(testCase["start"]?.intValue)
      let end = try #require(testCase["end"]?.intValue)
      let marker = try #require(testCase["marker"]?.stringValue?.first)
      let expected = WrapEdit(
        from: try #require(testCase["from"]?.intValue), to: try #require(testCase["to"]?.intValue),
        insert: try #require(testCase["insert"]?.stringValue),
        selStart: try #require(testCase["selStart"]?.intValue),
        selEnd: try #require(testCase["selEnd"]?.intValue))
      #expect(
        InlineStyles.wrapSelection(text, start: start, end: end, marker: marker) == expected,
        caseName(testCase))
    }
  }
}
