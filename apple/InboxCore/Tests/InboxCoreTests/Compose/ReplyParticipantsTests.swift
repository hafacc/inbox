import Testing

@testable import InboxCore

// android's ComposeHelpersTest case for a reply's people.
@Suite struct ReplyParticipantsTests {
  @Test func aReplysPeopleComeFromTheMessagesHeaders() {
    let headers = [
      GmailHeader(name: "From", value: "Sam <sam@proton.example.net>"),
      GmailHeader(name: "Reply-To", value: "list@example.com"),
      GmailHeader(name: "To", value: "Jordan <jordan@example.com>, cat@example.com"),
    ]
    let participants = Compose.replyParticipants(
      GmailMessage(id: "m", payload: GmailMessagePart(headers: headers)))
    #expect(participants.from == [Mailbox(name: "Sam", email: "sam@proton.example.net")])
    #expect(participants.replyTo.map(\.email) == ["list@example.com"])
    #expect(participants.to.map(\.email) == ["jordan@example.com", "cat@example.com"])
    #expect(participants.cc.isEmpty)
    #expect(Compose.offersReplyAll(participants, ownAddresses: ["jordan@example.com"]))
  }
}
