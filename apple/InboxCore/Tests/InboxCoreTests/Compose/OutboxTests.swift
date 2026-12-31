import Foundation
import Testing

@testable import InboxCore

// android's core ComposeHelpersTest cases for the outbox and address rules.

@Test func failedSendsSayWhatHappenedAndWhatToDo() {
  let stopped = "It kept failing, so it stopped trying. Send it again to try once more."
  #expect(Outbox.failureText("unavailable", "Gmail said no.") == stopped)
  #expect(Outbox.failureText(nil, nil) == stopped)
  #expect(Outbox.failureText("rejected", "Address bounced") == "Address bounced")
  #expect(
    Outbox.failureText("rejected", " ")
      == "It was refused. Edit it to check the addresses, then send again.")
  #expect(Outbox.failureText("new-code", "Server text") == "Server text")
  #expect(
    Outbox.failureText("from-mismatch", "The draft is from a@example.com")
      == "The draft's sender was changed somewhere else. Edit it to check the From address, then send again."
  )
  #expect(!Outbox.canSendAgain("draft-missing"))
  #expect(Outbox.canSendAgain("unavailable"))
}

@Test func blockedSendsSayWhatTheyWaitForAndCanBeSentAgain() {
  #expect(Outbox.blockedText(.signIn) == "Waiting for you to sign in again")
  #expect(Outbox.blockedText(.resend) == "Sending from @hafa.cc isn't set up yet")
  #expect(Outbox.blockedText(nil) == "Waiting until it can be sent")
  var blocked = OutboxDoc(
    id: "o", draftId: "d", from: "test@hafa.cc", status: .blocked, sendAt: 0, blockedOn: .resend)
  #expect(blocked.canSendAgain)
  #expect(!blocked.inFlight)
  #expect(
    OutboxDoc(
      id: "o",
      fields: [
        "draftId": .string("d"), "sendAt": .number(0), "status": .string("blocked"),
        "blockedOn": .string("sign-in"),
      ])?.blockedOn == .signIn)
  blocked.status = .failed
  blocked.errorCode = "not-owned"
  #expect(!blocked.canSendAgain)
  blocked.errorCode = "unavailable"
  #expect(blocked.canSendAgain)
  blocked.status = .retrying
  #expect(!blocked.canSendAgain)
  #expect(blocked.inFlight)
}

@Test func retryingSendsSayWhenTheyTryNext() throws {
  let zone = try #require(TimeZone(identifier: "America/New_York"))
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = zone
  let next = try #require(
    calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 14, minute: 5)))
  #expect(
    Outbox.retryingText(Int64(next.timeIntervalSince1970 * 1000), timeZone: zone)
      == "Not sent yet · trying again at 14:05")
  #expect(Outbox.retryingText(nil) == "Not sent yet · trying again soon")
  #expect(Outbox.retryingDetail("network", "Couldn't reach Gmail.") == "Couldn't reach Gmail.")
  #expect(Outbox.retryingDetail("rate-limited", nil) == "Sending limit reached.")
  #expect(Outbox.retryingDetail("network", " ") == nil)
}

@Test func sentDocsGoTwoMinutesAfterSendingResendOnesOnceFiled() {
  var sent = OutboxDoc(
    id: "o", draftId: "d", from: "a@x.example.com", status: .sent, sendAt: 0, sentAt: 1_000,
    via: .gmail)
  #expect(!Outbox.readyToDelete(sent, now: 1_000 + Outbox.sentKeepMs - 1))
  #expect(Outbox.readyToDelete(sent, now: 1_000 + Outbox.sentKeepMs))
  sent.via = .resend
  sent.filed = false
  #expect(!Outbox.readyToDelete(sent, now: 1_000 + Outbox.sentKeepMs))
  sent.filed = true
  #expect(Outbox.readyToDelete(sent, now: 1_000 + Outbox.sentKeepMs))
  sent.status = .waiting
  #expect(!Outbox.readyToDelete(sent, now: 1_000 + Outbox.sentKeepMs))
}

@Test func cancelingARetryLostOnTheNetworkMayComeTooLate() {
  var doc = OutboxDoc(
    id: "o", draftId: "d", from: "a@x.example.com", status: .retrying, sendAt: 0,
    lastErrorCode: "network")
  #expect(Outbox.mayHaveGone(doc))
  doc.lastErrorCode = "rate-limited"
  #expect(!Outbox.mayHaveGone(doc))
}

@Test func addressProblemsSayWhichAddress() {
  #expect(ComposeAddress.addressProblem([Mailbox(name: "Ana", email: " ana@example.com ")]) == nil)
  #expect(
    ComposeAddress.addressProblem([
      Mailbox(name: "", email: "bo@example.com"), Mailbox(name: "Ana", email: "ana@"),
      Mailbox(name: "", email: ""),
    ]) == "ana@ isn't a valid email address. Fix or remove it.")
  #expect(
    ComposeAddress.addressProblem([Mailbox(name: "", email: " ")])
      == "One of the addresses is empty. Remove it and try again.")
  #expect(
    ComposeAddress.addressProblem(InvalidAddressError(address: "a,b@c"))
      == "a,b@c isn't a valid email address. Fix or remove it.")
  #expect(ComposeAddress.addressProblem(CocoaError(.fileNoSuchFile)) == nil)
}

@Test func deliverableAddressesHaveADomainWithADot() {
  #expect(ComposeAddress.isEmailAddress(" ana@example.com "))
  #expect(!ComposeAddress.isEmailAddress("ana@example"))
  #expect(!ComposeAddress.isEmailAddress("ana lopez@example.com"))
  #expect(!ComposeAddress.isEmailAddress("ana@example.com."))
}

@Test func buildProblemsNameTheAddressOrHeader() {
  #expect(
    Compose.buildProblem(InvalidAddressError(address: "a,b@c"))
      == "a,b@c isn't a valid email address. Fix or remove it.")
  #expect(
    Compose.buildProblem(InvalidHeaderError(header: "Subject"))
      == "The message's Subject header can't be sent safely.")
  #expect(Compose.buildProblem(CocoaError(.fileNoSuchFile)) == nil)
}
