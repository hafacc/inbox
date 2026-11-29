import Foundation
import Testing

@testable import InboxCore

@Suite struct MessageReadingTests {
  private let palette = DarkPalette(
    page: Rgba(red: 32, green: 30, blue: 27, alpha: 1),
    text: Rgba(red: 238, green: 234, blue: 226, alpha: 1),
    link: Rgba(red: 163, green: 216, blue: 188, alpha: 1))

  private func part(_ mimeType: String, _ text: String) -> MimePart {
    MimePart(
      mimeType: mimeType,
      body: MimePartBody(
        size: Int64(text.utf8.count), data: MimeEncoding.base64Url(Array(text.utf8))))
  }

  @Test func htmlBodyIsCleanedAndDarkened() throws {
    let payload = MimePart(
      mimeType: "multipart/alternative",
      parts: [
        part("text/plain", "Hi"),
        part("text/html", "<p style=\"color:#000000\">Hi</p><script>x()</script>"),
      ])
    let body = Mime.extractBody(payload)
    let light = try #require(MessageReading.displayedBody(body))
    #expect(!light.isPlainText)
    #expect(!light.html.contains("script"))
    let dark = try #require(MessageReading.displayedBody(body, darkPalette: palette))
    #expect(dark.html.contains("!important"))
    let document = MessageReading.document(dark, showImages: false, colors: "")
    #expect(document.hasPrefix("<!doctype html><html data-plain>"))
    #expect(document.contains("img-src data: blob:"))
  }

  @Test func plainTextBodyKeepsLinesAndLinks() throws {
    let body = Mime.extractBody(part("text/plain", "See https://example.com\n<b>\n\n"))
    let shown = try #require(MessageReading.displayedBody(body))
    #expect(shown.isPlainText)
    #expect(shown.html.contains("<a href=\"https://example.com\">https://example.com</a>"))
    #expect(shown.html.hasSuffix("\n&lt;b&gt;</div>"))
  }

  @Test func inlinePartsBecomeDataUrls() {
    let payload = MimePart(
      mimeType: "multipart/related",
      parts: [
        part("text/html", "<img src=\"cid:a@x\"><img src=\"cid:b@x\">"),
        MimePart(
          partId: "1", mimeType: "image/png",
          headers: [MimeHeader(name: "Content-ID", value: "<a@x>")],
          body: MimePartBody(size: 3, data: "AAEC")),
        MimePart(
          partId: "2", mimeType: "image/gif",
          headers: [MimeHeader(name: "Content-ID", value: "<b@x>")],
          body: MimePartBody(attachmentId: "att", size: 3)),
      ])
    let body = Mime.extractBody(payload)
    #expect(MessageReading.cidUrls(body) == ["a@x": "data:image/png;base64,AAEC"])
    #expect(
      MessageReading.cidUrls(body, fetched: ["2": "AAEC"])["b@x"] == "data:image/gif;base64,AAEC")
    #expect(
      MessageReading.cidMissing([body.inline[1]]) == ["b@x": "3 B · Opens when you're back online"])
  }
}
