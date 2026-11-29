import Foundation

/// what the device records when it claims a send now (the server's attempt record).
public struct DeviceClaim: Sendable, Hashable {
  /// the draft's Gmail message id, which the sent message keeps.
  public let draftMessageId: String
  /// the draft's `Message-ID` header, when it has one.
  public let messageIdHeader: String?
  /// a random id of this claim.
  public let deviceClaim: String

  /// a claim with these fields.
  public init(draftMessageId: String, messageIdHeader: String?, deviceClaim: String) {
    self.draftMessageId = draftMessageId
    self.messageIdHeader = messageIdHeader
    self.deviceClaim = deviceClaim
  }
}

/// a message Gmail sent: its id and thread.
public struct SentMessage: Sendable, Hashable {
  /// the sent message's Gmail id.
  public let messageId: String
  /// its thread's Gmail id.
  public let threadId: String

  /// a sent message with these ids.
  public init(messageId: String, threadId: String) {
    self.messageId = messageId
    self.threadId = threadId
  }
}

/// what sending a send now from the device talks to.
@MainActor
public protocol DirectSendDeps {
  /// the draft's Gmail message id and headers (`drafts.get`, metadata).
  func readDraft(_ draftId: String) async throws -> (messageId: String, headers: [HeaderLine])

  /// claim the outbox doc in a transaction, deciding again on the doc as stored
  /// (``DirectSend/directSendDecision(_:)``); false when it isn't this device's to send.
  ///
  /// May throw.
  func claim(_ claim: DeviceClaim) async throws -> Bool

  /// `drafts.send`: the sent message.
  func sendDraft(_ draftId: String) async throws -> SentMessage

  /// record the doc this device claimed under `deviceClaim` as sent (queued by Firestore while
  /// offline).
  func recordSent(_ sent: SentMessage, deviceClaim: String)

  /// record the doc this device claimed under `deviceClaim` as refused (`failed`, `rejected`).
  func recordRefused(_ message: String, deviceClaim: String)

  /// a fresh claim id.
  func newClaimId() -> String

  /// the clock, epoch milliseconds.
  func now() -> Int64
}

/// how a send now from the device ended.
public enum DirectSendResult: String, Sendable, Hashable {
  /// sent and recorded.
  case sent
  /// gmail refused it for good; recorded as failed.
  case refused
  /// not claimed: the server's task sends it as usual.
  case server
  /// claimed, but its outcome is the server's to settle once the lease ends, unless Gmail's
  /// answer comes after the timeout and is recorded first.
  case left
}

extension DirectSend {
  // the rules' limit on a refusal's message.
  private static let refusalTextMax = 2000

  /// what a send Gmail refused for good records for the user, as the server words it.
  public static func refusalText(_ detail: String) -> String {
    let advice = ". Edit it to check the addresses, then send again."
    var said = JavaScriptText.trim(detail)
    if said.hasSuffix(".") { said.removeLast() }
    return said.isEmpty
      ? "Gmail refused it\(advice)"
      : "Gmail refused it (\(said.prefix(refusalTextMax - 100)))\(advice)"
  }

  // records Gmail's answer under the claim id as the server would, however late it came.
  @MainActor
  private static func recordAnswer(
    _ deps: some DirectSendDeps, _ answer: Result<SentMessage, any Error>, deviceClaim: String
  ) -> DirectSendResult {
    switch answer {
    case .success(let sent):
      deps.recordSent(sent, deviceClaim: deviceClaim)
      return .sent
    case .failure(let error):
      let google = error as? GoogleAPIError
      let failure = google.map { GmailFailure(status: $0.status, reason: $0.reason) }
      if directSendFailure(failure) == .rejected {
        let message = google?.message ?? String(describing: error)
        deps.recordRefused(refusalText(message), deviceClaim: deviceClaim)
        return .refused
      } else {
        return .left
      }
    }
  }

  /// send a send now from the device once its undo window has ended and
  /// ``directSendDecision(_:)`` said so, as Android's core `sendDirectly`: read the draft's
  /// headers and check its From is the doc's, as the server does; claim the doc (`sending`, with
  /// the handover recorded); hand the draft to Gmail unless the claim took longer than
  /// ``directHandoverMaxMs``; then record the result under its claim id as the server would.
  ///
  /// Nothing is retried: a failure other than a clean refusal leaves the doc `sending` for the
  /// server's takeover, which looks the message up before sending, so it never goes twice. With
  /// no answer within `timeoutMs` (``directSendTimeoutMs``), it returns ``DirectSendResult/left``
  /// but keeps the call going and still records Gmail's answer when it comes, which the rules
  /// accept only while this device's claim stands.
  @MainActor
  public static func sendDirectly(
    _ deps: some DirectSendDeps, draftId: String, from: String,
    timeoutMs: Int64 = directSendTimeoutMs
  ) async -> DirectSendResult {
    guard let (draftMessageId, headers) = try? await deps.readDraft(draftId),
      draftSender(headers) == PlainAddress.addressKey(from)
    else { return .server }
    let messageIdHeader = headers.first { $0.name.lowercased() == "message-id" }?.value
    let started = deps.now()
    let deviceClaim = deps.newClaimId()
    let claim = DeviceClaim(
      draftMessageId: draftMessageId, messageIdHeader: messageIdHeader, deviceClaim: deviceClaim)
    guard (try? await deps.claim(claim)) == true else { return .server }
    if deps.now() - started > directHandoverMaxMs { return .left }
    let answer = Task { @MainActor in
      do {
        return Result<SentMessage, any Error>.success(try await deps.sendDraft(draftId))
      } catch {
        return .failure(error)
      }
    }
    // whichever comes first, Gmail's answer or the timeout, ends the wait; the call itself goes
    // on.
    let gate = FirstAnswer()
    let onTime = await withCheckedContinuation { continuation in
      gate.continuation = continuation
      Task { @MainActor in gate.resume(await answer.value) }
      gate.timer = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(timeoutMs))
        gate.resume(nil)
      }
    }
    if let onTime {
      return recordAnswer(deps, onTime, deviceClaim: deviceClaim)
    } else {
      Task { @MainActor in _ = recordAnswer(deps, await answer.value, deviceClaim: deviceClaim) }
      return .left
    }
  }
}

// hands the first of several results to a waiting continuation and drops the rest.
@MainActor
private final class FirstAnswer {
  var continuation: CheckedContinuation<Result<SentMessage, any Error>?, Never>?
  var timer: Task<Void, Never>?

  func resume(_ result: Result<SentMessage, any Error>?) {
    timer?.cancel()
    continuation?.resume(returning: result)
    continuation = nil
  }
}
