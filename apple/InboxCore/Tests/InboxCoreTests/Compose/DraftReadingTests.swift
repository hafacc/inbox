import Foundation
import Testing

@testable import InboxCore

/// the web composer's draft reading cases (`web/src/lib/compose/compose-model.spec.ts`).
@Suite struct DraftReadingTests {
  private let quote = QuotedMessage(
    from: Mailbox(name: "Maya Chen", email: "maya.chen@gmail.example.com"),
    date: Int64(
      DateComponents(
        calendar: Calendar(identifier: .gregorian), timeZone: newYork, year: 2026, month: 11,
        day: 2, hour: 11, minute: 50
      ).date!.timeIntervalSince1970 * 1000),
    text: "Lunch on Friday?\n\nMaya",
    html: "<div>Lunch on Friday?<img src=\"cid:ii_map\"></div>")

  @Test func typedBodyComesBackWithoutTheSignature() {
    #expect(
      DraftReading.splitSignature("Hi **there**\r\n\r\n-- \r\n— Jordan").body == "Hi **there**")
    #expect(
      DraftReading.splitSignature("Hi **there**\r\n\r\n-- \r\n— Jordan").signature == "— Jordan")
    #expect(DraftReading.splitSignature("No signature\n") == ("No signature", nil))
    #expect(DraftReading.splitSignature("-- \n— Jordan") == ("", "— Jordan"))
  }

  @Test func replyDraftReadsBackWithoutItsQuote() {
    for signature in ["— Jordan", nil] {
      for body in ["Friday works.", ""] {
        let text = Compose.bodyParts(body, signature: signature, quote: quote, timeZone: newYork)
          .text
        let split = DraftReading.splitDraftText(text)
        #expect(split.quote?.hasPrefix("On Mon, Nov 2, 2026 at 11:50") == true)
        #expect(DraftReading.splitSignature(split.body ?? "").body == body)
        let read = DraftReading.read(text: text, subject: "Re: Lunch", inReplyTo: "<a@x.example>")
        #expect(read.mode == .reply)
        #expect(read.markdown == body)
        #expect(read.signature == signature)
      }
    }
    #expect(DraftReading.splitDraftText("Just text") == ("Just text", nil))
  }

  @Test func quoteIsRebuiltFromItsText() throws {
    let text = Compose.bodyParts("Yes", signature: nil, quote: quote, timeZone: newYork).text
    let quoteText = try #require(DraftReading.splitDraftText(text).quote)
    #expect(
      DraftReading.quoteFromText(quoteText, timeZone: newYork)
        == QuotedMessage(from: quote.from, date: quote.date, text: quote.text, html: nil))
    #expect(DraftReading.quoteFromText("Some other line:") == nil)
  }

  @Test func forwardKeepsItsOriginalInTheBody() {
    let text = "FYI\n\n---------- Forwarded message ---------\nFrom: Sam <sam@example.com>"
    let read = DraftReading.read(text: text, subject: "Fwd: Plans", inReplyTo: "<a@x.example>")
    #expect(read.mode == .forward)
    #expect(read.markdown == text)
    #expect(read.quoteText == nil)
    #expect(DraftReading.read(text: "Hi", subject: "Hello", inReplyTo: nil).mode == .new)
  }
}
