import Foundation
import Testing

@testable import InboxCore

// `DirectSend.sendDirectly` in the same steps as Android's core SendDirectlyTest, with a short
// timeout in place of its virtual clock.
@MainActor
private final class FakeSend: DirectSendDeps {
  var calls: [String] = []
  var claims: [DeviceClaim] = []
  var refusals: [String] = []
  var clock: Int64 = 1_000
  var claimTakes: Int64 = 0
  var claimAnswer: () throws -> Bool = { true }
  var readError: (any Error)?
  var sendError: (any Error)?
  var sendTakes: Duration = .zero
  var sendNeverAnswers = false
  var fromHeader = "Ana <Ana@gmail.example.com>"

  func readDraft(_ draftId: String) async throws -> (messageId: String, headers: [HeaderLine]) {
    if let readError { throw readError }
    calls.append("read \(draftId)")
    return (
      "m-1",
      [
        HeaderLine(name: "From", value: fromHeader),
        HeaderLine(name: "Message-ID", value: "<a@mail.gmail.com>"),
      ]
    )
  }

  func claim(_ claim: DeviceClaim) async throws -> Bool {
    calls.append("claim")
    claims.append(claim)
    clock += claimTakes
    return try claimAnswer()
  }

  func sendDraft(_ draftId: String) async throws -> SentMessage {
    calls.append("send \(draftId)")
    if sendNeverAnswers {
      // a call that hangs and ignores cancellation, as a stuck network call can.
      await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in }
    }
    try await Task.sleep(for: sendTakes)
    if let sendError { throw sendError }
    return SentMessage(messageId: "m-1", threadId: "t-1")
  }

  func recordSent(_ sent: SentMessage, deviceClaim: String) {
    calls.append("sent \(sent.messageId) \(sent.threadId) \(deviceClaim)")
  }

  func recordRefused(_ message: String, deviceClaim: String) {
    calls.append("refused \(deviceClaim)")
    refusals.append(message)
  }

  func newClaimId() -> String { "claim-0123456789abcdef" }

  func now() -> Int64 { clock }
}

private let from = "ana@gmail.example.com"
private let shortTimeout: Int64 = 100

@MainActor @Test func sendsOnceAndRecordsIt() async {
  let fake = FakeSend()
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .sent)
  #expect(fake.calls == ["read d-1", "claim", "send d-1", "sent m-1 t-1 claim-0123456789abcdef"])
  #expect(
    fake.claims == [
      DeviceClaim(
        draftMessageId: "m-1", messageIdHeader: "<a@mail.gmail.com>",
        deviceClaim: "claim-0123456789abcdef")
    ])
}

@MainActor @Test func leavesAnUnreadableOrForeignDraftUnclaimed() async {
  let fake = FakeSend()
  fake.readError = GoogleAPIError(status: 404, message: "gone")
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .server)
  fake.readError = nil
  fake.fromHeader = "bob@example.com"
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .server)
  #expect(fake.calls == ["read d-1"])
}

@MainActor @Test func doesNotSendWhenTheClaimIsRefusedOrFails() async {
  let fake = FakeSend()
  fake.claimAnswer = { false }
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .server)
  fake.claimAnswer = { throw URLError(.notConnectedToInternet) }
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .server)
  #expect(fake.calls == ["read d-1", "claim", "read d-1", "claim"])
}

@MainActor @Test func leavesASlowClaimToTheServer() async {
  let fake = FakeSend()
  fake.claimTakes = DirectSend.directHandoverMaxMs + 1
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .left)
  #expect(fake.calls == ["read d-1", "claim"])
}

@MainActor @Test func recordsACleanRefusalAndLeavesAnythingElse() async {
  let fake = FakeSend()
  fake.sendError = GoogleAPIError(
    status: 400, message: "Invalid To header", reason: "invalidArgument")
  #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .refused)
  #expect(
    fake.refusals == [
      "Gmail refused it (Invalid To header). Edit it to check the addresses, then send again."
    ])
  #expect(fake.calls.last == "refused claim-0123456789abcdef")
  let others: [any Error] = [
    GoogleAPIError(status: 503, message: "busy"), GoogleAPIError(status: 429, message: "slow down"),
    GoogleAPIError(status: 404, message: "gone"), URLError(.networkConnectionLost),
  ]
  for error in others {
    fake.calls = []
    fake.sendError = error
    #expect(await DirectSend.sendDirectly(fake, draftId: "d-1", from: from) == .left)
    #expect(fake.calls == ["read d-1", "claim", "send d-1"])
  }
}

@MainActor @Test func recordsASendGmailConfirmsAfterTheTimeoutWithoutSendingAgain() async throws {
  let fake = FakeSend()
  fake.sendTakes = .milliseconds(shortTimeout * 3)
  #expect(
    await DirectSend.sendDirectly(fake, draftId: "d-1", from: from, timeoutMs: shortTimeout)
      == .left)
  #expect(fake.calls == ["read d-1", "claim", "send d-1"])
  try await Task.sleep(for: .milliseconds(shortTimeout * 5))
  #expect(fake.calls == ["read d-1", "claim", "send d-1", "sent m-1 t-1 claim-0123456789abcdef"])
}

@MainActor @Test func recordsACleanRefusalAfterTheTimeoutAndLeavesAnyOtherLateFailure()
  async throws
{
  let fake = FakeSend()
  fake.sendTakes = .milliseconds(shortTimeout * 3)
  fake.sendError = GoogleAPIError(
    status: 400, message: "Invalid To header", reason: "invalidArgument")
  #expect(
    await DirectSend.sendDirectly(fake, draftId: "d-1", from: from, timeoutMs: shortTimeout)
      == .left)
  try await Task.sleep(for: .milliseconds(shortTimeout * 5))
  #expect(fake.calls.last == "refused claim-0123456789abcdef")
  fake.calls = []
  fake.sendError = GoogleAPIError(status: 503, message: "busy")
  #expect(
    await DirectSend.sendDirectly(fake, draftId: "d-1", from: from, timeoutMs: shortTimeout)
      == .left)
  try await Task.sleep(for: .milliseconds(shortTimeout * 5))
  #expect(fake.calls == ["read d-1", "claim", "send d-1"])
}

// the fake's send never returns, so getting an answer at all shows the timeout ended the wait;
// the time limit fails the test, rather than hanging it, if it doesn't.
@MainActor @Test(.timeLimit(.minutes(1)))
func leavesASendGmailNeverAnswersOnceTheTimeoutPasses() async {
  let fake = FakeSend()
  fake.sendNeverAnswers = true
  #expect(
    await DirectSend.sendDirectly(fake, draftId: "d-1", from: from, timeoutMs: shortTimeout)
      == .left)
  #expect(fake.calls == ["read d-1", "claim", "send d-1"])
}

@Test func aRefusalSaysWhatGmailSaidAndWhatToDo() {
  #expect(
    DirectSend.refusalText(" Invalid To header. ")
      == "Gmail refused it (Invalid To header). Edit it to check the addresses, then send again.")
  #expect(
    DirectSend.refusalText("")
      == "Gmail refused it. Edit it to check the addresses, then send again.")
}
