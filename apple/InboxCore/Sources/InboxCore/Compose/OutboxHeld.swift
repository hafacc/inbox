import Foundation

/// a send queued on the device, as the Outbox's held-sends rule sees it.
public struct QueuedSend: Sendable, Hashable, Codable {
  /// the draft's id on this device.
  public let localId: String
  /// the outbox doc it writes or rewrites, once it has an id.
  public let outboxId: String?
  /// whether this device has written its outbox doc already.
  public let docWritten: Bool

  /// make a queued send.
  public init(localId: String, outboxId: String?, docWritten: Bool) {
    self.localId = localId
    self.outboxId = outboxId
    self.docWritten = docWritten
  }
}

/// a draft kept on the device, as ``OutboxHeld/goneSendDrafts(_:docIds:unheard:)`` sees it.
public struct KeptSendDraft: Sendable, Hashable, Codable {
  /// the draft's id on this device.
  public let localId: String
  /// the outbox doc its send was written as, once written.
  public let outboxId: String?
  /// whether a send is waiting to write (or rewrite) its doc.
  public let sendWaiting: Bool
  /// whether it changed since Gmail last got it.
  public let dirty: Bool
  /// whether it was discarded, Gmail's copy still to be deleted.
  public let deleted: Bool

  /// make a kept draft.
  public init(localId: String, outboxId: String?, sendWaiting: Bool, dirty: Bool, deleted: Bool) {
    self.localId = localId
    self.outboxId = outboxId
    self.sendWaiting = sendWaiting
    self.dirty = dirty
    self.deleted = deleted
  }
}

/// a send made on the device gets its outbox doc only once Gmail has saved its draft, so offline
/// it has none yet; until then the Outbox lists it as held on the device, and a kept draft whose
/// doc went unseen is dropped (`shared/src/outbox-held.ts`).
public enum OutboxHeld {
  /// what a held send's row says in place of its time or status.
  public static let heldSendStatus = "Waiting for a connection"

  /// the local ids of queued sends the Outbox lists as held on the device: those with no outbox
  /// doc yet, neither written by this device nor among the docs (`docIds`) it has heard of.
  public static func heldSendIds(_ sends: [QueuedSend], docIds: [String]) -> [String] {
    let known = Set(docIds)
    return sends.filter { send in
      if send.docWritten { return false }
      if let outboxId = send.outboxId, known.contains(outboxId) {
        return false
      } else {
        return true
      }
    }.map(\.localId)
  }

  /// the local ids of kept drafts whose send is over though this device never saw it sent.
  ///
  /// each names an outbox doc of which no doc, nor a Bcc copy's, is left among `docIds` (deleted by
  /// another device once sent, or canceled there), has no send waiting and owes Gmail nothing, so
  /// Gmail holds all there is of it. A doc this device wrote and hasn't heard back from yet
  /// (`unheard`) doesn't count as gone. Asked only once the outbox has loaded from the server.
  public static func goneSendDrafts(
    _ drafts: [KeptSendDraft], docIds: [String], unheard: Set<String>
  ) -> [String] {
    let sends = Set(docIds.map(OutboxCopies.baseOutboxId))
    return drafts.filter { draft in
      if let outboxId = draft.outboxId {
        return !draft.sendWaiting && !draft.dirty && !draft.deleted && !sends.contains(outboxId)
          && !unheard.contains(outboxId)
      } else {
        return false
      }
    }.map(\.localId)
  }
}
