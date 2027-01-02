import Foundation
import Testing

@testable import InboxCore

@Suite struct MimeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("mime-fixtures.json")
  }

  @Test func charset() throws {
    for testCase in try fixtureCases(cases, "charset") {
      let data = try #require(testCase["data"]?.stringValue)
      let charset = try #require(testCase["charset"]?.stringValue)
      #expect(
        Mime.decodeBase64UrlText(data, charset: charset) == testCase["text"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func contentType() throws {
    for testCase in try fixtureCases(cases, "contentType") {
      #expect(
        Mime.charsetOf(testCase["contentType"]?.stringValue) == testCase["charset"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func body() throws {
    for testCase in try fixtureCases(cases, "body") {
      let payload = try readingDecode(testCase["payload"], as: MimePart.self)
      let expected = try readingDecode(testCase["expect"], as: MessageBody.self)
      #expect(Mime.extractBody(payload) == expected, caseName(testCase))
    }
  }

  @Test func address() throws {
    for testCase in try fixtureCases(cases, "address") {
      let expected = try readingDecode(testCase["expect"], as: [Mailbox].self)
      #expect(
        Mime.parseAddressList(testCase["value"]?.stringValue) == expected, caseName(testCase))
    }
  }

  @Test func entities() throws {
    for testCase in try fixtureCases(cases, "entities") {
      let value = try #require(testCase["value"]?.stringValue)
      #expect(Mime.decodeEntities(value) == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func base64UrlBytes() {
    #expect(Mime.decodeBase64Url("-_-_") == [0xFB, 0xFF, 0xBF])
  }

  @Test func headersIgnoreCase() {
    #expect(Mime.headerValue([MimeHeader(name: "SUBJECT", value: "Hi")], "subject") == "Hi")
    #expect(Mime.headerValue(nil, "Subject") == nil)
  }

  @Test func walksDepthFirst() throws {
    let first = try #require(cases["body"]?.arrayValue?.first)
    let payload = try readingDecode(first["payload"], as: MimePart.self)
    var seen: [String] = []
    Mime.walkParts(payload) { part, ancestors in
      seen.append("\(ancestors.count):\(part.mimeType)")
    }
    #expect(
      seen == [
        "0:multipart/mixed", "1:multipart/related", "2:multipart/alternative", "3:text/plain",
        "3:text/html", "2:image/png", "1:application/pdf", "1:message/rfc822", "2:text/html",
      ])
  }
}
