import Foundation
import Testing

@testable import InboxCore

@Suite struct WebLinkFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("web-link-fixtures.json")
  }

  private func covered(_ text: String, _ link: WebLink) -> [String: String] {
    let units = Array(text.utf16)
    return [
      "text": String(decoding: units[link.start..<link.end], as: UTF16.self), "href": link.href,
    ]
  }

  private func expected(_ value: JSONValue?) -> [String: String]? {
    value?.objectValue?.compactMapValues(\.stringValue)
  }

  @Test func find() throws {
    let find = try #require(cases["find"]?.arrayValue)
    #expect(!find.isEmpty)
    for testCase in find {
      let text = try #require(testCase["text"]?.stringValue)
      let found = WebLinks.findWebLinks(text).map { link in covered(text, link) }
      let links = (testCase["links"]?.arrayValue ?? []).compactMap(expected)
      #expect(found == links, caseName(testCase))
    }
  }

  @Test func pieces() {
    #expect(
      WebLinks.webLinkPieces("see example.com/x, then") == [
        WebLinkPiece(text: "see ", href: nil),
        WebLinkPiece(text: "example.com/x", href: "https://example.com/x"),
        WebLinkPiece(text: ", then", href: nil),
      ])
    #expect(WebLinks.webLinkPieces("").isEmpty)
    #expect(
      WebLinks.webLinkPieces("https://example.com") == [
        WebLinkPiece(text: "https://example.com", href: "https://example.com")
      ])
  }

  @Test func address() throws {
    let address = try #require(cases["address"]?.arrayValue)
    #expect(!address.isEmpty)
    for testCase in address {
      let typed = try #require(testCase["typed"]?.stringValue)
      #expect(
        WebLinks.linkAddress(typed) == testCase["expect"]?.stringValue, Comment(rawValue: typed))
    }
  }

  @Test func safe() throws {
    let safe = try #require(cases["safe"]?.arrayValue)
    #expect(!safe.isEmpty)
    for testCase in safe {
      let href = try #require(testCase["href"]?.stringValue)
      #expect(WebLinks.safeHref(href) == testCase["expect"]?.stringValue, Comment(rawValue: href))
    }
  }

  @Test func finished() throws {
    let finished = try #require(cases["finished"]?.arrayValue)
    #expect(!finished.isEmpty)
    for testCase in finished {
      let before = try #require(testCase["before"]?.stringValue)
      let link = WebLinks.finishedWebLink(before).map { link in covered(before, link) }
      #expect(link == expected(testCase["link"]), Comment(rawValue: before))
    }
  }
}
