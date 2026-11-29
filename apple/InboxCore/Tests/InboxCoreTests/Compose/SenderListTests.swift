import Testing

@testable import InboxCore

// android's SendersTest, case for case.
@Suite struct SenderListTests {
  let sendAs = [
    GmailSendAs(sendAsEmail: "old@example.com", displayName: "Old", verificationStatus: "pending"),
    GmailSendAs(
      sendAsEmail: "work@example.com", displayName: "Jordan at work",
      verificationStatus: "accepted"),
    GmailSendAs(
      sendAsEmail: "jordan.lee@example.com", displayName: "Jordan Lee", isPrimary: true,
      isDefault: true),
  ]

  @Test func listsHafaCcOnceActiveThenGmailThenVerifiedAliases() {
    #expect(
      SenderList.senders(
        sendAs, accountEmail: "jordan.lee@example.com", activeAddress: "test@hafa.cc")
        == [
          Mailbox(name: "Jordan Lee", email: "test@hafa.cc"),
          Mailbox(name: "Jordan Lee", email: "jordan.lee@example.com"),
          Mailbox(name: "Jordan at work", email: "work@example.com"),
        ])
  }

  @Test func leavesHafaCcOutUntilItIsActiveAndFallsBackToTheAccountAddress() {
    #expect(
      SenderList.senders(sendAs, accountEmail: "jordan.lee@example.com", activeAddress: nil).map(
        \.email) == ["jordan.lee@example.com", "work@example.com"])
    #expect(
      SenderList.senders([], accountEmail: "me@gmail.example.com", activeAddress: nil)
        == [Mailbox(name: "", email: "me@gmail.example.com")])
  }

  @Test func aSenderKeepsItsDisplayNameElseTheFallbackGoes() {
    let senders = [Mailbox(name: "Jordan Lee", email: "jordan.lee@example.com")]
    let fallback = Mailbox(name: "", email: "other@example.com")
    #expect(
      SenderList.sender(for: "Jordan.Lee@example.com", in: senders, fallback: fallback)
        == senders[0])
    #expect(SenderList.sender(for: "x@example.com", in: senders, fallback: fallback) == fallback)
  }

  // web's send-as.spec "the saved default wins, then Gmail's default, then the first", on
  // Android's rule.
  @Test func theSavedDefaultWinsThenGmailsDefaultThenTheFirst() {
    let list = [
      GmailSendAs(
        sendAsEmail: "jordan.lee@example.com", displayName: "Jordan Lee", isPrimary: true,
        verificationStatus: "accepted"),
      GmailSendAs(
        sendAsEmail: "jordan@example.org", displayName: "Jordan", isDefault: true,
        verificationStatus: "accepted"),
      GmailSendAs(sendAsEmail: "pending@x.example.net", verificationStatus: "pending"),
    ]
    let senders = SenderList.senders(
      list, accountEmail: "jordan.lee@example.com", activeAddress: "test@hafa.cc")
    #expect(
      SenderList.defaultSender(senders, sendAs: list, savedDefault: "TEST@hafa.cc")?.email
        == "test@hafa.cc")
    #expect(
      SenderList.defaultSender(senders, sendAs: list, savedDefault: "gone@x.example.net")?.email
        == "jordan@example.org")
    #expect(
      SenderList.defaultSender(senders, sendAs: [], savedDefault: nil)?.email == "test@hafa.cc")
  }

  @Test func gmailsDefaultCountsOnlyWhenGmailLetsItSend() {
    let list = [
      GmailSendAs(sendAsEmail: "jordan.lee@example.com", isPrimary: true),
      GmailSendAs(sendAsEmail: "old@example.com", isDefault: true, verificationStatus: "pending"),
    ]
    let senders = [
      Mailbox(name: "", email: "jordan.lee@example.com"),
      Mailbox(name: "", email: "old@example.com"),
    ]
    #expect(
      SenderList.defaultSender(senders, sendAs: list, savedDefault: nil)?.email
        == "jordan.lee@example.com")
    #expect(SenderList.defaultSender([], sendAs: list, savedDefault: nil) == nil)
  }
}
