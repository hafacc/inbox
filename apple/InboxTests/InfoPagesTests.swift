import Foundation
import Testing

@testable import Inbox

/// the privacy and support pages read from their Markdown, as the app shows them; Android's
/// `InfoPagesTest`, case for case.
@Suite struct InfoPagesTests {
  private func plain(_ spans: [InfoSpan]) -> String { spans.map(\.text).joined() }

  @Test func headingsParagraphsAndLists() throws {
    let blocks = InfoBlock.parse(
      """
      # Title

      First line
      runs on.

      ## Section

      - **One** item
        that runs on.
      - Two
      After the list.
      """)
    #expect(blocks.count == 4)
    #expect(blocks[0] == .heading(level: 1, spans: [InfoSpan(text: "Title")]))
    #expect(blocks[1] == .paragraph([InfoSpan(text: "First line runs on.")]))
    #expect(blocks[2] == .heading(level: 2, spans: [InfoSpan(text: "Section")]))
    guard case .bullets(let items) = blocks[3] else {
      Issue.record("not a list")
      return
    }
    #expect(items[0] == [InfoSpan(text: "One", bold: true), InfoSpan(text: " item that runs on.")])
    #expect(plain(items[1]) == "Two After the list.")
  }

  @Test func linksOpenAsOnTheWeb() {
    let spans = InfoText.spans(
      "See the [privacy policy](/privacy/), [GitHub](https://github.com/hafacc/inbox), "
        + "https://myaccount.google.com/connections. Or email support@inbox.hafa.cc.")
    let links = spans.compactMap { span in span.href.map { "\(span.text) -> \($0)" } }
    #expect(
      links == [
        "privacy policy -> https://inbox.hafa.cc/privacy/",
        "GitHub -> https://github.com/hafacc/inbox",
        "https://myaccount.google.com/connections -> https://myaccount.google.com/connections",
        "support@inbox.hafa.cc -> mailto:support@inbox.hafa.cc",
      ])
    #expect(spans.last?.text == ".")
  }

  @Test func aLinkToABundledPageNamesIt() {
    #expect(InfoPage.at("/privacy/") == .privacy)
    #expect(InfoPage.at("/privacy") == .privacy)
    #expect(InfoPage.at("https://inbox.hafa.cc/support/") == .support)
    #expect(InfoPage.at("https://inbox.hafa.cc/support") == .support)
    #expect(InfoPage.at("https://inbox.hafa.cc/") == nil)
    #expect(InfoPage.at("https://example.com/privacy") == nil)
    #expect(InfoPage.at("mailto:support@inbox.hafa.cc") == nil)
  }

  @Test func anAddressWithoutAName() {
    #expect(InfoText.spans("your @hafa.cc address") == [InfoSpan(text: "your @hafa.cc address")])
  }

  @Test func theBundledPagesRead() {
    for page in [InfoPage.privacy, .support] {
      let blocks = InfoBlock.parse(page.markdown)
      guard case .heading(1, _) = blocks.first else {
        Issue.record("\(page) has no title")
        continue
      }
      #expect(
        !blocks.contains { block in
          if case .paragraph(let spans) = block { plain(spans).contains("**") } else { false }
        })
      #expect(blocks.contains { if case .heading(2, _) = $0 { true } else { false } })
    }
    let privacy = InfoBlock.parse(InfoPage.privacy.markdown)
    #expect(InfoBlock.title(privacy) == "Privacy")
    #expect(privacy.contains { if case .bullets = $0 { true } else { false } })
  }
}
