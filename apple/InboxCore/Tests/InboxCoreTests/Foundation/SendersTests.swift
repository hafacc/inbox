import Testing

@testable import InboxCore

@Suite struct SendersTests {
  @Test func namesOneSenderInFullAndSeveralByFirstNameTheAccountAsMe() {
    let maya = InitialsPerson(name: "Maya Chen", email: "maya@x.example.com")
    let me = InitialsPerson(name: "Jordan Lee", email: "test@hafa.cc")
    let bot = InitialsPerson(name: "", email: "noreply@github.com")
    #expect(Senders.sendersLabel([maya], selfEmail: "test@hafa.cc") == "Maya Chen")
    #expect(Senders.sendersLabel([me], selfEmail: "Test@hafa.cc") == "me")
    #expect(Senders.sendersLabel([maya, me], selfEmail: "test@hafa.cc") == "Maya, me")
    #expect(
      Senders.sendersLabel([bot, maya, me, bot], selfEmail: "test@hafa.cc") == "noreply, Maya, me …"
    )
    #expect(Senders.sendersLabel([], selfEmail: "test@hafa.cc") == "(no sender)")
  }
}
