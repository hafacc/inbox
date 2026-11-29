import Foundation
import Testing

@testable import InboxCore

/// runs the `markdown`, `write`, `links`, `plain` and `draft` cases of `rich-fixtures.json`;
/// `typing` is each editor's own (what typing into Tiptap or Compose Rich Editor makes).
@Suite struct RichFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("rich-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  private func blocks(_ value: JSONValue?) throws -> [RichBlock] {
    try #require(value).decode([RichBlock].self)
  }

  @Test func markdown() throws {
    for testCase in try section("markdown") {
      let markdown = try #require(testCase["markdown"]?.stringValue)
      let expected = try blocks(testCase["blocks"])
      let html = try #require(testCase["html"]?.stringValue)
      #expect(RichText.markdownToRich(markdown) == expected, caseName(testCase))
      #expect(
        ComposeMarkdown.normalizeHtml(RichText.richToHtml(expected))
          == ComposeMarkdown.normalizeHtml(html), caseName(testCase))
      #expect(
        RichText.richToMarkdown(expected) == testCase["text"]?.stringValue, caseName(testCase))
    }
  }

  @Test func write() throws {
    for testCase in try section("write") {
      let given = try blocks(testCase["blocks"])
      let text = try #require(testCase["text"]?.stringValue)
      #expect(RichText.richToMarkdown(given) == text, caseName(testCase))
      #expect(
        RichText.markdownToRich(text, bareLinks: false) == (try blocks(testCase["reread"])),
        caseName(testCase))
      if let html = testCase["html"]?.stringValue {
        #expect(
          ComposeMarkdown.normalizeHtml(RichText.richToHtml(given))
            == ComposeMarkdown.normalizeHtml(html), caseName(testCase))
      }
    }
  }

  @Test func links() throws {
    for testCase in try section("links") {
      let markdown = try #require(testCase["markdown"]?.stringValue)
      let parsed = RichText.markdownToRich(markdown)
      try #require(parsed.count == 1, caseName(testCase))
      guard case .paragraph(let runs) = parsed[0] else {
        Issue.record(caseName(testCase))
        continue
      }
      let select = try #require(testCase["select"]).decode([Int].self)
      let request = RichLinks.linkRequest(runs, start: select[0], end: select[1])
      let dialog = try #require(testCase["dialog"]).decode([String: String].self)
      #expect(
        ["mode": request.mode.rawValue, "text": request.text, "href": request.href] == dialog,
        caseName(testCase))
      let changed: [RichRun]
      if testCase["remove"]?.boolValue == true {
        let link = try #require(RichLinks.runLinkAround(runs, offset: request.start))
        changed = RichLinks.removeLink(runs, link: link)
      } else {
        changed = RichLinks.saveLink(
          runs, request: request, text: try #require(testCase["text"]?.stringValue),
          typedHref: try #require(testCase["href"]?.stringValue))
      }
      #expect(
        RichText.richToMarkdown([.paragraph(runs: changed)]) == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func plain() throws {
    for testCase in try section("plain") {
      let markdown = try #require(testCase["markdown"]?.stringValue)
      let text = try #require(testCase["text"]?.stringValue)
      #expect(RichText.plainLinks(markdown) == text, caseName(testCase))
      #expect(
        RichText.draftLinks(
          text, html: ComposeMarkdown.markdownToHtml(markdown, bareLinks: false)) == markdown,
        caseName(testCase))
    }
  }

  @Test func draft() throws {
    for testCase in try section("draft") {
      #expect(
        RichText.draftLinks(
          try #require(testCase["text"]?.stringValue), html: testCase["html"]?.stringValue)
          == testCase["markdown"]?.stringValue, caseName(testCase))
    }
  }
}
