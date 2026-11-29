import Foundation
import Testing

@testable import InboxCore

@Suite struct ComposeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("compose-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  private func string(_ value: JSONValue?) throws -> String {
    try #require(value?.stringValue)
  }

  private func mailbox(_ value: JSONValue?) throws -> Mailbox {
    try #require(value).decode(Mailbox.self)
  }

  private func epoch(_ value: JSONValue?) throws -> Int64 {
    try #require(LocalTime.toEpoch(try string(value), timeZone: newYork))
  }

  private func quote(_ value: JSONValue) throws -> QuotedMessage {
    QuotedMessage(
      from: try mailbox(value["from"]), date: try epoch(value["dateLocal"]),
      text: try string(value["text"]), html: value["html"]?.stringValue)
  }

  private func bytes(_ value: JSONValue?) throws -> [UInt8] {
    [UInt8](try #require(Data(base64Encoded: try string(value))))
  }

  /// a fixture's `ComposeInput`; the calendar fixtures build theirs the same way.
  func mimeInput(_ value: JSONValue) throws -> ComposeInput {
    ComposeInput(
      from: try mailbox(value["from"]),
      to: try #require(value["to"]).decode([Mailbox].self),
      cc: try #require(value["cc"]).decode([Mailbox].self),
      bcc: try #require(value["bcc"]).decode([Mailbox].self),
      subject: try string(value["subject"]), markdown: try string(value["markdown"]),
      html: value["html"]?.stringValue, signature: value["signature"]?.stringValue,
      inReplyTo: value["inReplyTo"]?.stringValue,
      references: try #require(value["references"]).decode([String].self),
      quote: try value["quote"].map(quote),
      inlineImages: try #require(value["inlineImages"]?.arrayValue).map { image in
        MimeInlineImage(
          filename: try string(image["filename"]), mimeType: try string(image["mimeType"]),
          data: try bytes(image["data"]), contentId: try string(image["contentId"]))
      },
      attachments: try #require(value["attachments"]?.arrayValue).map { file in
        MimeAttachment(
          filename: try string(file["filename"]), mimeType: try string(file["mimeType"]),
          data: try bytes(file["data"]))
      },
      calendar: try value["calendar"].map { calendar in
        CalendarPart(
          method: try string(calendar["method"]), content: try string(calendar["content"]))
      },
      extraHeaders: try #require(value["extraHeaders"]).decode([[String]].self).map { pair in
        HeaderLine(name: pair[0], value: pair[1])
      },
      boundary: try string(value["boundary"]))
  }

  @Test func markdown() throws {
    for testCase in try section("markdown") {
      let markdown = try string(testCase["markdown"])
      #expect(
        ComposeMarkdown.normalizeHtml(ComposeMarkdown.markdownToHtml(markdown))
          == testCase["html"]?.stringValue, caseName(testCase))
      #expect(
        ComposeMarkdown.markdownToText(markdown) == testCase["text"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func body() throws {
    for testCase in try section("body") {
      let parts = ComposeMarkdown.bodyParts(
        try string(testCase["body"]), signature: testCase["signature"]?.stringValue,
        quote: try testCase["quote"].map(quote), timeZone: newYork)
      #expect(
        ComposeMarkdown.normalizeHtml(parts.html) == testCase["html"]?.stringValue,
        caseName(testCase))
      #expect(parts.text == testCase["text"]?.stringValue, caseName(testCase))
    }
  }

  @Test func attribution() throws {
    for testCase in try section("attribution") {
      #expect(
        ComposeQuote.quoteAttribution(
          try mailbox(testCase["from"]), date: try epoch(testCase["dateLocal"]),
          timeZone: newYork) == testCase["expect"]?.stringValue,
        Comment(rawValue: testCase["expect"]?.stringValue ?? "?"))
    }
  }

  @Test func quoteText() throws {
    for testCase in try section("quoteText") {
      #expect(
        ComposeQuote.quoteText(try quote(try #require(testCase["quote"])), timeZone: newYork)
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func quotableHtml() throws {
    for testCase in try section("quotableHtml") {
      #expect(
        ComposeQuote.quotableHtml(try string(testCase["html"]))
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func quotedContentIds() throws {
    for testCase in try section("quotedContentIds") {
      #expect(
        ComposeQuote.quotedContentIds(testCase["html"]?.stringValue)
          == (try #require(testCase["expect"]).decode([String].self)), caseName(testCase))
    }
  }

  @Test func splitText() throws {
    for testCase in try section("splitText") {
      #expect(
        ComposeQuote.splitQuotedText(try string(testCase["text"]))
          == QuoteSplit(
            body: try string(testCase["body"]), quote: testCase["quote"]?.stringValue),
        caseName(testCase))
    }
  }

  @Test func splitHtml() throws {
    for testCase in try section("splitHtml") {
      #expect(
        ComposeQuote.splitQuotedHtml(try string(testCase["html"]))
          == QuoteSplit(
            body: try string(testCase["body"]), quote: testCase["quote"]?.stringValue),
        caseName(testCase))
    }
  }

  @Test func splitHtmlStaysFast() {
    let quote = "<div class=\"gmail_quote\"><blockquote type=\"cite\">x</blockquote></div>"
    let html = "<p>reply</p>\(String(repeating: quote, count: 5000))<p>trailing text</p>"
    var found: String?
    let seconds = cpuSeconds { found = ComposeQuote.splitQuotedHtml(html).quote }
    #expect(found == nil)
    // a debug build takes about half a second; rescanning the body for each marker takes a minute.
    #expect(seconds < 5, "took \(seconds) s")
  }

  @Test func largeHtmlStaysFast() throws {
    for testCase in try section("largeHtml") {
      let name = testCase["name"]?.stringValue ?? "?"
      let html =
        try string(testCase["before"])
        + String(
          repeating: try string(testCase["repeat"]),
          count: try #require(testCase["times"]?.intValue))
        + String(
          repeating: try string(testCase["after"]), count: testCase["afterTimes"]?.intValue ?? 1)
      let units = Array(html.utf16)
      func prefix(_ length: Int) -> String { JavaScriptText.string(units[0..<length]) }
      let split = testCase["function"]?.stringValue == "splitQuotedHtml"
      var result: (body: String, quote: String?) = ("", nil)
      let seconds = cpuSeconds {
        if split {
          let found = ComposeQuote.splitQuotedHtml(html)
          result = (found.body, found.quote)
        } else {
          result = (ComposeQuote.quotableHtml(html), nil)
        }
      }
      // a debug build takes at most about a second on the slowest case; the quadratic scans these
      // cases guard against took many minutes.
      #expect(seconds < 5, "\(name) took \(seconds) s")
      if split {
        let quoteStart = testCase["quoteStart"]?.intValue
        #expect(
          result.body == prefix(try #require(testCase["bodyLength"]?.intValue)), "\(name)")
        #expect(
          result.quote == quoteStart.map { start in JavaScriptText.string(units[start...]) },
          "\(name)")
      } else {
        #expect(
          result.body == prefix(try #require(testCase["keptLength"]?.intValue)), "\(name)")
      }
    }
  }

  // the processor time `work` takes on this thread, which a busy machine's other work doesn't add
  // to as it does to the time on the clock.
  private func cpuSeconds(_ work: () -> Void) -> Double {
    var start = timespec()
    var end = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &start)
    work()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &end)
    return Double(end.tv_sec - start.tv_sec) + Double(end.tv_nsec - start.tv_nsec) / 1e9
  }

  @Test func subjects() throws {
    for testCase in try section("replySubject") {
      let subject = try string(testCase["subject"])
      #expect(
        ComposeReply.replySubject(subject) == testCase["expect"]?.stringValue,
        Comment(rawValue: subject))
    }
    for testCase in try section("forwardSubject") {
      let subject = try string(testCase["subject"])
      #expect(
        ComposeReply.forwardSubject(subject) == testCase["expect"]?.stringValue,
        Comment(rawValue: subject))
    }
  }

  @Test func replyHeaders() throws {
    for testCase in try section("replyHeaders") {
      let source = try #require(testCase["source"]).decode(ReplySource.self)
      let expected = try #require(testCase["expect"]).decode(ReplyHeaders?.self)
      #expect(ComposeReply.replyHeaders(source) == expected, caseName(testCase))
    }
  }

  @Test func answerHeaders() throws {
    for testCase in try section("answerHeaders") {
      let source = try #require(testCase["source"]).decode(ReplySource.self)
      let forward = try #require(testCase["forward"]?.boolValue as Bool?)
      let answer = ComposeReply.answerHeaders(source, forward: forward)
      #expect(
        answer == (try #require(testCase["expect"]).decode(AnswerHeaders.self)),
        caseName(testCase))
      let message = try ComposeMime.buildMime(
        ComposeInput(
          from: Mailbox(name: "", email: "test@hafa.cc"),
          to: [Mailbox(name: "", email: "bob@example.com")], subject: answer.subject,
          markdown: "Hi", inReplyTo: answer.inReplyTo, references: answer.references,
          boundary: "b0"))
      let head = try #require(message.components(separatedBy: "\r\n\r\n").first)
      let start = try #require(head.range(of: "Subject:")).lowerBound
      let end = try #require(head.range(of: "\r\nMIME-Version:")).lowerBound
      #expect(String(head[start..<end]) == testCase["mime"]?.stringValue, caseName(testCase))
    }
  }

  @Test func recipients() throws {
    for testCase in try section("recipients") {
      let original = try #require(testCase["original"]).decode(ReplyParticipants.self)
      let own = try #require(testCase["own"]).decode([String].self)
      let replyAll = try #require(testCase["replyAll"]?.boolValue as Bool?)
      #expect(
        ComposeReply.replyRecipients(original, ownAddresses: own, replyAll: replyAll)
          == (try #require(testCase["expect"]).decode(ReplyRecipients.self)), caseName(testCase))
    }
  }

  @Test func offersReplyAll() throws {
    for testCase in try section("offersReplyAll") {
      let original = try #require(testCase["original"]).decode(ReplyParticipants.self)
      let own = try #require(testCase["own"]).decode([String].self)
      #expect(
        ComposeReply.offersReplyAll(original, ownAddresses: own)
          == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func replyFrom() throws {
    for testCase in try section("replyFrom") {
      let original = try #require(testCase["original"]).decode(ReplyParticipants.self)
      let own = try #require(testCase["own"]).decode([String].self)
      #expect(
        ComposeReply.replyFromAddress(
          original, ownAddresses: own, fallback: try string(testCase["fallback"]))
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func mailbox() throws {
    for testCase in try section("mailbox") {
      let mailbox = try mailbox(testCase["mailbox"])
      #expect(
        try ComposeAddress.formatMailbox(mailbox) == testCase["expect"]?.stringValue,
        Comment(rawValue: mailbox.name))
    }
    for testCase in try section("invalidMailbox") {
      let mailbox = try mailbox(testCase["mailbox"])
      #expect(throws: InvalidAddressError.self, caseName(testCase)) {
        try ComposeAddress.formatMailbox(mailbox)
      }
    }
  }

  @Test func emailAddress() throws {
    for testCase in try section("emailAddress") {
      #expect(
        ComposeAddress.isEmailAddress(try string(testCase["text"]))
          == testCase["expect"]?.boolValue,
        caseName(testCase))
    }
  }

  @Test func encodings() throws {
    for testCase in try section("headerText") {
      let text = try string(testCase["text"])
      #expect(
        MimeEncoding.encodeHeaderText(text) == testCase["expect"]?.stringValue,
        Comment(rawValue: text))
    }
    for testCase in try section("fold") {
      #expect(
        MimeEncoding.foldHeader(try string(testCase["name"]), try string(testCase["value"]))
          == testCase["expect"]?.stringValue, caseName(testCase))
    }
    for testCase in try section("qp") {
      let text = try string(testCase["text"])
      #expect(
        MimeEncoding.quotedPrintable(text) == testCase["expect"]?.stringValue,
        Comment(rawValue: text))
    }
    for testCase in try section("base64Lines") {
      let text = try string(testCase["utf8"])
      #expect(
        MimeEncoding.base64Lines(MimeEncoding.utf8(text)) == testCase["expect"]?.stringValue,
        Comment(rawValue: "\(text.utf16.count) characters"))
    }
  }

  @Test func mime() throws {
    for testCase in try section("mime") {
      let input = try mimeInput(try #require(testCase["input"]))
      #expect(
        try ComposeMime.buildMime(input, timeZone: newYork) == testCase["expect"]?.stringValue,
        caseName(testCase))
    }
  }

  @Test func invalidHeader() throws {
    for testCase in try section("invalidHeader") {
      let input = try mimeInput(try #require(testCase["input"]))
      #expect(throws: InvalidHeaderError.self, caseName(testCase)) {
        try ComposeMime.buildMime(input, timeZone: newYork)
      }
    }
  }

  @Test func addressThatWouldAddHeaderThrows() {
    let input = ComposeInput(
      from: Mailbox(name: "Ana", email: "test@hafa.cc"),
      cc: [Mailbox(name: "", email: "eve@example.net\r\nBcc: x@example.net")], subject: "Hi",
      markdown: "Hello", boundary: "t")
    #expect(throws: InvalidAddressError.self) { try ComposeMime.buildMime(input) }
  }

  @Test func messageUsesCrlfAndLeavesDateToGmail() throws {
    let message = try Compose.buildMime(
      ComposeInput(
        from: Mailbox(name: "Ana", email: "test@hafa.cc"),
        to: [Mailbox(name: "Bob", email: "bob@example.com")], subject: "Hi", markdown: "Hello",
        boundary: "t"))
    let bare = message.replacingOccurrences(of: "\r\n", with: "")
    #expect(!bare.contains("\r") && !bare.contains("\n"))
    #expect(message.hasSuffix("\r\n"))
    #expect(!message.hasPrefix("Date:") && !message.contains("\r\nDate:"))
    #expect(!message.lowercased().contains("\r\nmessage-id:"))
  }
}
