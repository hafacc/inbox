import Foundation

/// a draft message the saved copy holds.
public struct SavedDraftMessage: Sendable, Hashable, Codable {
  /// gmail message id.
  public let messageId: String
  /// gmail thread id of its saved thread.
  public let threadId: String

  /// make a saved draft message.
  public init(messageId: String, threadId: String) {
    self.messageId = messageId
    self.threadId = threadId
  }
}

/// gmail's drafts as the saved copy last listed them.
public struct SavedDraftRefs: Sendable, Hashable, Codable {
  /// the listing, newest first.
  public let refs: [GmailDraftRef]
  /// saved draft messages the listing didn't name, so listing again for them alone is skipped.
  public let unmatched: [String]

  /// make saved refs.
  public init(refs: [GmailDraftRef], unmatched: [String]) {
    self.refs = refs
    self.unmatched = unmatched
  }

  /// nothing listed yet.
  public static let none = SavedDraftRefs(refs: [], unmatched: [])
}

/// a draft this device holds, as Drafts sees it.
public struct OfflineLocalDraft: Sendable, Hashable, Codable {
  /// its id on this device.
  public let localId: String
  /// the Gmail thread it is in, when known.
  public let threadId: String?
  /// its Gmail message id as last saved there, when it was.
  public let messageId: String?
  /// gmail message ids of its earlier saves, which a saved copy synced before its last save still
  /// holds.
  public let formerMessageIds: [String]
  /// where it stands.
  public let state: LocalDraftState

  /// make a local draft.
  public init(
    localId: String, threadId: String?, messageId: String?, formerMessageIds: [String] = [],
    state: LocalDraftState
  ) {
    self.localId = localId
    self.threadId = threadId
    self.messageId = messageId
    self.formerMessageIds = formerMessageIds
    self.state = state
  }

  private enum CodingKeys: String, CodingKey {
    case localId, threadId, messageId, formerMessageIds, state
  }

  /// decode a local draft; absent `formerMessageIds` means none.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    localId = try container.decode(String.self, forKey: .localId)
    threadId = try container.decodeIfPresent(String.self, forKey: .threadId)
    messageId = try container.decodeIfPresent(String.self, forKey: .messageId)
    formerMessageIds =
      try container.decodeIfPresent([String].self, forKey: .formerMessageIds) ?? []
    state = try container.decode(LocalDraftState.self, forKey: .state)
  }
}

/// what Drafts is built from.
public struct OfflineDraftsInput: Sendable, Hashable, Codable {
  /// the saved copy's draft messages.
  public let saved: [SavedDraftMessage]
  /// the saved listing of Gmail's drafts.
  public let refs: [GmailDraftRef]
  /// outbox docs, any status.
  public let docs: [OutboxDraftDoc]
  /// drafts this device is sending.
  public let sending: [SendingDraft]
  /// drafts the device knows went (see ``OfflineDrafts/sentDrafts(_:docs:known:saved:)``).
  public let sent: [GmailDraftRef]
  /// drafts this device holds.
  public let local: [OfflineLocalDraft]

  /// make an input.
  public init(
    saved: [SavedDraftMessage], refs: [GmailDraftRef] = [], docs: [OutboxDraftDoc] = [],
    sending: [SendingDraft] = [], sent: [GmailDraftRef] = [], local: [OfflineLocalDraft] = []
  ) {
    self.saved = saved
    self.refs = refs
    self.docs = docs
    self.sending = sending
    self.sent = sent
    self.local = local
  }
}

/// a saved draft's parts as offline editing sees them.
public struct OfflineDraftParts: Sendable, Hashable, Codable {
  /// a file of the draft: an attachment or inline image.
  public struct File: Sendable, Hashable, Codable {
    /// whether the saved copy holds its bytes.
    public let held: Bool

    /// make a file.
    public init(held: Bool) {
      self.held = held
    }
  }

  /// whether it is encrypted (its raw is needed to decrypt it).
  public let encrypted: Bool
  /// whether the saved copy has every header the composer reads back (Bcc included).
  public let headersKnown: Bool
  /// its attachments and inline images.
  public let files: [File]

  /// make parts.
  public init(encrypted: Bool, headersKnown: Bool, files: [File]) {
    self.encrypted = encrypted
    self.headersKnown = headersKnown
    self.files = files
  }
}

/// drafts offline: the saved copy keeps Gmail's drafts listing beside it, so a draft opens in the
/// composer offline, and Drafts is built from the saved copy and the device's own drafts
/// (`shared/src/offline-drafts.ts`).
public enum OfflineDrafts {
  private static let draftLabel = "DRAFT"

  /// the draft messages in saved threads' records (each thread id with its message ids and their
  /// labels), in the order given.
  public static func savedDraftMessages(_ threads: [(String, [(String, [String])])])
    -> [SavedDraftMessage]
  {
    var found: [SavedDraftMessage] = []
    for (threadId, messages) in threads {
      for (messageId, labels) in messages where labels.contains(draftLabel) {
        found.append(SavedDraftMessage(messageId: messageId, threadId: threadId))
      }
    }
    return found
  }

  /// whether Gmail's drafts should be listed again: a saved draft message is new to the listing.
  public static func draftsListingWanted(_ saved: [SavedDraftMessage], known: SavedDraftRefs)
    -> Bool
  {
    let named = Set(known.refs.map(\.messageId))
    let unmatched = Set(known.unmatched)
    return saved.contains { message in
      !named.contains(message.messageId) && !unmatched.contains(message.messageId)
    }
  }

  /// what to keep after listing Gmail's drafts (`listed`, newest first).
  public static func afterDraftsListing(_ listed: [GmailDraftRef], saved: [SavedDraftMessage])
    -> SavedDraftRefs
  {
    let named = Set(listed.map(\.messageId))
    return SavedDraftRefs(
      refs: listed,
      unmatched: saved.map(\.messageId).filter { messageId in !named.contains(messageId) }
        .sorted(by: JavaScriptText.precedes))
  }

  /// the drafts the device knows went, kept until the saved copy no longer holds them as drafts:
  /// `previous` plus every draft a `sent` doc names whose message `known` gives (the saved listing
  /// and this device's sends), less those whose message isn't a saved draft any more.
  public static func sentDrafts(
    _ previous: [GmailDraftRef], docs: [OutboxDraftDoc], known: [GmailDraftRef],
    saved: [SavedDraftMessage]
  ) -> [GmailDraftRef] {
    let savedIds = Set(saved.map(\.messageId))
    var byDraft: [String: GmailDraftRef] = [:]
    for ref in known where byDraft[ref.draftId] == nil { byDraft[ref.draftId] = ref }
    var next: [String: GmailDraftRef] = [:]
    for record in previous { next[record.messageId] = record }
    for doc in docs where doc.status == "sent" {
      if let ref = byDraft[doc.draftId] { next[ref.messageId] = ref }
    }
    return next.values.filter { record in savedIds.contains(record.messageId) }
      .sorted { left, right in JavaScriptText.precedes(left.messageId, right.messageId) }
  }

  /// saved draft messages that show nowhere: held by the Outbox, or known to have gone.
  ///
  /// Reads every field of `input` but `local`.
  public static func offlineHiddenDrafts(_ input: OfflineDraftsInput) -> Set<String> {
    let outbox = OutboxDrafts.outboxDrafts(input.refs, docs: input.docs, sending: input.sending)
    return outbox.messageIds.union(input.sent.map(\.messageId))
  }

  // saved draft messages the device's own drafts replace: thrown away, being sent, sent or
  // scheduled here, by their last save or an earlier one.
  private static func replacedHere(_ local: [OfflineLocalDraft]) -> Set<String> {
    Set(
      local.filter { draft in draft.state != .draft }.flatMap { draft in
        (draft.messageId.map { id in [id] } ?? []) + draft.formerMessageIds
      })
  }

  /// the threads Drafts shows offline, sorted: each saved thread with a draft message that isn't
  /// hidden (``offlineHiddenDrafts(_:)``) or one of this device's drafts that isn't a draft any
  /// more (thrown away, being sent, sent or scheduled here), by its last save or an earlier one;
  /// and each thread a draft of this device's is kept in.
  public static func offlineDraftThreads(_ input: OfflineDraftsInput) -> [String] {
    let hidden = offlineHiddenDrafts(input)
    let replaced = replacedHere(input.local)
    var threads = Set<String>()
    for message in input.saved
    where !hidden.contains(message.messageId) && !replaced.contains(message.messageId) {
      threads.insert(message.threadId)
    }
    for draft in input.local where draft.state == .draft {
      guard let threadId = draft.threadId else { continue }
      if let messageId = draft.messageId, hidden.contains(messageId) { continue }
      threads.insert(threadId)
    }
    return threads.sorted(by: JavaScriptText.precedes)
  }

  /// this device's drafts in no Gmail thread yet, by local id, sorted: a new message kept as a
  /// draft whose thread isn't known, unless its message (once saved to Gmail) is hidden
  /// (``offlineHiddenDrafts(_:)``) or already a saved draft message, whose thread shows it.
  public static func localOnlyDrafts(_ input: OfflineDraftsInput) -> [String] {
    let hidden = offlineHiddenDrafts(input)
    let saved = Set(input.saved.map(\.messageId))
    return input.local.filter { draft in
      guard draft.state == .draft, draft.threadId == nil else { return false }
      if let messageId = draft.messageId {
        return !hidden.contains(messageId) && !saved.contains(messageId)
      } else {
        return true
      }
    }.map(\.localId).sorted(by: JavaScriptText.precedes)
  }

  /// the saved draft to open offline: the newest the listing names whose message is `messageId`,
  /// or that is in one of `threadIds`, among those that show (as in
  /// ``offlineDraftThreads(_:)``); nil when the saved copy can't say which draft it is.
  public static func offlineDraftOf(
    _ input: OfflineDraftsInput, messageId: String? = nil, threadIds: [String] = []
  ) -> GmailDraftRef? {
    let hidden = offlineHiddenDrafts(input)
    let replaced = replacedHere(input.local)
    var savedThread: [String: String] = [:]
    for message in input.saved { savedThread[message.messageId] = message.threadId }
    let threads = Set(threadIds)
    for ref in input.refs {
      guard let threadId = savedThread[ref.messageId], !hidden.contains(ref.messageId),
        !replaced.contains(ref.messageId)
      else { continue }
      if ref.messageId == messageId || threads.contains(threadId) {
        return GmailDraftRef(draftId: ref.draftId, messageId: ref.messageId, threadId: threadId)
      }
    }
    return nil
  }

  /// whether a saved draft can be edited offline: Gmail's drafts.update replaces the whole draft,
  /// so only one whose saved copy holds all of it (not encrypted, every header, every file's
  /// bytes).
  public static func offlineEditable(_ parts: OfflineDraftParts) -> Bool {
    !parts.encrypted && parts.headersKnown && parts.files.allSatisfy(\.held)
  }
}
