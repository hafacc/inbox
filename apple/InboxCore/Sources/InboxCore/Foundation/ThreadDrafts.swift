import Foundation

/// a message of a Gmail thread as the draft rule sees it.
public struct GmailThreadMessage: Sendable, Hashable, Codable {
  /// gmail message id.
  public let id: String
  /// whether Gmail has it as a draft (the `DRAFT` label).
  public let draft: Bool

  /// make a message from its id and whether it is a draft.
  public init(id: String, draft: Bool) {
    self.id = id
    self.draft = draft
  }
}

/// where a draft this device holds stands.
public enum LocalDraftState: String, Sendable, Hashable, Codable {
  /// being written, or kept to finish later.
  case draft
  /// thrown away; Gmail's copy may not be deleted yet.
  case deleted
  /// sent from this device; Gmail hasn't shown the sent message yet.
  case sending
  /// its send scheduled from this device; Gmail may not show its last save yet.
  case scheduled
  /// sent from this device and gone; a thread or listing read before may still hold its draft.
  case sent
}

/// a draft of the thread this device holds.
public struct LocalThreadDraft: Sendable, Hashable, Codable {
  /// the draft's id on this device.
  public let localId: String
  /// gmail message id of the draft as last saved there; nil before it reaches Gmail.
  public let messageId: String?
  /// gmail message ids of its earlier saves, which a thread read before its last save still holds.
  public let formerMessageIds: [String]
  /// where it stands.
  public let state: LocalDraftState
  /// when it last changed, epoch milliseconds.
  public let updatedAt: Int64

  /// make a local draft from its fields.
  public init(
    localId: String, messageId: String?, formerMessageIds: [String] = [],
    state: LocalDraftState, updatedAt: Int64
  ) {
    self.localId = localId
    self.messageId = messageId
    self.formerMessageIds = formerMessageIds
    self.state = state
    self.updatedAt = updatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case localId, messageId, formerMessageIds, state, updatedAt
  }

  /// decode a local draft; absent `formerMessageIds` means none.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    localId = try container.decode(String.self, forKey: .localId)
    messageId = try container.decodeIfPresent(String.self, forKey: .messageId)
    formerMessageIds =
      try container.decodeIfPresent([String].self, forKey: .formerMessageIds) ?? []
    state = try container.decode(LocalDraftState.self, forKey: .state)
    updatedAt = try container.decode(Int64.self, forKey: .updatedAt)
  }
}

/// one entry of a thread as it shows.
public enum ThreadEntry: Sendable, Hashable {
  /// a sent or received message, Gmail's copy.
  case message(id: String)
  /// a draft only Gmail has.
  case draft(id: String)
  /// a draft (or a message being sent) as this device holds it.
  case local(localId: String, sending: Bool)
  /// a send the Outbox holds: its draft's Gmail message id (nil before it reaches Gmail) and this
  /// device's copy of it, when it holds one.
  case scheduled(id: String?, localId: String?)
}

/// what a thread's row says of its mail not sent yet.
public enum RowDraftMark: String, Sendable, Hashable, Codable {
  /// a send of it failed.
  case notSent
  /// it has a draft.
  case draft
  /// it has a send the Outbox holds.
  case scheduled
}

/// a draft the device keeps a record of, for ``ThreadDrafts/heldDraftStates(_:)``.
public struct KeptDraftRecord: Sendable, Hashable, Codable {
  /// the draft's id on this device.
  public let localId: String
  /// whether the record is a delete waiting for Gmail.
  public let deleted: Bool

  /// make a record from the draft's id and whether it is a delete.
  public init(localId: String, deleted: Bool) {
    self.localId = localId
    self.deleted = deleted
  }
}

/// what the device knows of its drafts, for ``ThreadDrafts/heldDraftStates(_:)``.
public struct HeldDraftsInput: Sendable, Hashable, Codable {
  /// drafts the device keeps a record of.
  public let kept: [KeptDraftRecord]
  /// drafts thrown away here: in their undo window, or their delete in Gmail not done.
  public let thrown: [String]
  /// drafts being sent from here, until Gmail shows the sent message.
  public let sending: [String]
  /// drafts whose send was scheduled here, until their thread shows Gmail's copy.
  public let scheduled: [String]
  /// drafts sent from here whose send went, for the rest of the session.
  public let sent: [String]

  /// make an input from the kept records and the drafts thrown away, being sent, scheduled and
  /// sent.
  public init(
    kept: [KeptDraftRecord], thrown: [String], sending: [String], scheduled: [String] = [],
    sent: [String] = []
  ) {
    self.kept = kept
    self.thrown = thrown
    self.sending = sending
    self.scheduled = scheduled
    self.sent = sent
  }

  private enum CodingKeys: String, CodingKey {
    case kept, thrown, sending, scheduled, sent
  }

  /// decode an input; absent `scheduled` or `sent` means none.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    kept = try container.decode([KeptDraftRecord].self, forKey: .kept)
    thrown = try container.decode([String].self, forKey: .thrown)
    sending = try container.decode([String].self, forKey: .sending)
    scheduled = try container.decodeIfPresent([String].self, forKey: .scheduled) ?? []
    sent = try container.decodeIfPresent([String].self, forKey: .sent) ?? []
  }
}

/// a draft the device holds, as ``ThreadDrafts/heldDraftStates(_:)`` gives it.
public struct HeldDraftState: Sendable, Hashable, Codable {
  /// the draft's id on this device.
  public let localId: String
  /// where it stands.
  public let state: LocalDraftState
  /// whether the device keeps a record of it (else only this session's memory knows it).
  public let kept: Bool

  /// make a held draft from its id, state and whether it is kept.
  public init(localId: String, state: LocalDraftState, kept: Bool) {
    self.localId = localId
    self.state = state
    self.kept = kept
  }
}

/// how a thread's drafts show, Gmail's and this device's (`shared/src/thread-drafts.ts`).
public enum ThreadDrafts {
  /// the entries a thread shows, in order, from Gmail's messages and this device's drafts.
  ///
  /// Gmail's messages keep their order (`messages` oldest first). A Gmail draft that a local
  /// draft saved (its message id, or one of its earlier saves') shows the local one in its place,
  /// or nothing when it was deleted or sent. A sent message Gmail has is shown as Gmail's,
  /// whatever the device holds for it. Local drafts Gmail doesn't have yet (not deleted or sent)
  /// go at the end, oldest change first. A draft in the Outbox (its Gmail message id in `outbox`)
  /// is a scheduled entry instead, Gmail's copy or the device's, unless the device holds it as
  /// sending, threw it away or sent it; so is a draft the device holds as scheduled, before Gmail
  /// has it or shows its last save. Scheduled entries come last, each once, in the order their drafts would have shown.
  public static func threadEntries(
    _ messages: [GmailThreadMessage], local: [LocalThreadDraft], outbox: Set<String> = []
  ) -> [ThreadEntry] {
    var byMessage: [String: LocalThreadDraft] = [:]
    for draft in local {
      for id in draft.formerMessageIds { byMessage[id] = draft }
    }
    for draft in local {
      if let messageId = draft.messageId { byMessage[messageId] = draft }
    }
    var placed = Set<String>()
    var entries: [ThreadEntry] = []
    var scheduled: [ThreadEntry] = []
    var seen = Set<String>()
    func schedule(_ id: String?, _ held: LocalThreadDraft?) {
      let key = held.map { draft in "local:\(draft.localId)" } ?? "message:\(id ?? "")"
      if seen.insert(key).inserted {
        scheduled.append(.scheduled(id: held?.messageId ?? id, localId: held?.localId))
      }
    }
    for message in messages {
      let held = byMessage[message.id]
      if let held { placed.insert(held.localId) }
      if !message.draft {
        entries.append(.message(id: message.id))
      } else if let held {
        if shows(held, outbox) {
          entries.append(localEntry(held))
        } else if held.state != .deleted && held.state != .sent {
          schedule(message.id, held)
        }
      } else if outbox.contains(message.id) {
        schedule(message.id, nil)
      } else {
        entries.append(.draft(id: message.id))
      }
    }
    let unplaced = local.enumerated()
      .filter { _, draft in !placed.contains(draft.localId) }
      .sorted { left, right in
        if left.element.updatedAt != right.element.updatedAt {
          left.element.updatedAt < right.element.updatedAt
        } else if left.element.localId != right.element.localId {
          JavaScriptText.precedes(left.element.localId, right.element.localId)
        } else {
          left.offset < right.offset
        }
      }
      .map { _, draft in draft }
    for draft in unplaced {
      if shows(draft, outbox) {
        entries.append(localEntry(draft))
      } else if draft.state == .scheduled || (draft.state == .draft && draft.messageId != nil) {
        schedule(draft.messageId, draft)
      }
    }
    return entries + scheduled
  }

  /// whether a thread's row says it has a draft: what its open thread shows
  /// (``threadEntries(_:local:outbox:)``) holds a draft, Gmail's or this device's, and not one
  /// being sent.
  public static func hasDraft(
    _ messages: [GmailThreadMessage], local: [LocalThreadDraft], outbox: Set<String> = []
  ) -> Bool {
    threadEntries(messages, local: local, outbox: outbox).contains { entry in
      switch entry {
      case .draft: true
      case .local(_, let sending): !sending
      default: false
      }
    }
  }

  /// whether a thread Gmail's listing puts in Drafts shows there.
  ///
  /// it holds a draft its open thread would show as one (``hasDraft(_:local:outbox:)``), so not one
  /// whose every draft is being sent, sent, scheduled or thrown away here, or held by the Outbox. A
  /// thread whose messages hold no draft at all (read before the draft Gmail listed it for) shows,
  /// as nothing says otherwise.
  public static func draftsListShows(
    _ messages: [GmailThreadMessage], local: [LocalThreadDraft], outbox: Set<String> = []
  ) -> Bool {
    !messages.contains { message in message.draft }
      || hasDraft(messages, local: local, outbox: outbox)
  }

  /// what a thread's row says of its mail not sent yet.
  ///
  /// Not sent when a send of it failed (`failed`), else Draft when it has a draft
  /// (``hasDraft(_:local:outbox:)``), else Scheduled when it has a send the Outbox holds:
  /// `scheduled` (an outbox doc, Gmail's listing or a send queued here names its thread), or its
  /// entries hold a scheduled one. A thread this device is sending a message of says neither, so a
  /// send with undo isn't Scheduled while its undo lasts.
  public static func rowDraftMark(
    _ messages: [GmailThreadMessage], local: [LocalThreadDraft], outbox: Set<String> = [],
    scheduled: Bool = false, failed: Bool = false
  ) -> RowDraftMark? {
    if failed {
      return .notSent
    } else if hasDraft(messages, local: local, outbox: outbox) {
      return .draft
    } else if local.contains(where: { draft in draft.state == .sending }) {
      return nil
    } else {
      let held =
        scheduled
        || threadEntries(messages, local: local, outbox: outbox).contains { entry in
          if case .scheduled = entry { true } else { false }
        }
      return held ? .scheduled : nil
    }
  }

  private static func shows(_ draft: LocalThreadDraft, _ outbox: Set<String>) -> Bool {
    if draft.state == .deleted || draft.state == .scheduled || draft.state == .sent {
      false
    } else {
      draft.state == .sending || draft.messageId.map { id in !outbox.contains(id) } ?? true
    }
  }

  private static func localEntry(_ draft: LocalThreadDraft) -> ThreadEntry {
    .local(localId: draft.localId, sending: draft.state == .sending)
  }

  private static let snippetLength = 200

  /// a draft's first words for its line in the thread: its markdown body as plain text.
  public static func draftSnippet(_ markdown: String) -> String {
    let images = /!\[[^\]]*\]\([^)]*\)/.matchingSemantics(.unicodeScalar)
    let links = /\[([^\]]*)\]\([^)]*\)/.matchingSemantics(.unicodeScalar)
    let marks = Set("*_~`#>\\".unicodeScalars)
    let withoutImages = markdown.replacing(images, with: " ")
    let withoutLinks = withoutImages.replacing(links) { match in match.1 }
    let withoutMarks = String(
      String.UnicodeScalarView(
        withoutLinks.unicodeScalars.filter { scalar in
          !marks.contains(scalar)
        }))
    let collapsed = JavaScriptText.trim(JavaScriptText.collapseWhitespace(withoutMarks))
    return JavaScriptText.prefix(collapsed, units: snippetLength)
  }

  /// the thread whose draft opens in place of a thread a tap on its row, or Enter on it, just
  /// opened.
  ///
  /// in Drafts a row opens its draft in the composer, a reply's too, and the thread stays closed.
  /// Nil outside Drafts, for any other step (`eventType` other than `tap` or `enter`), or when the
  /// step opened nothing new.
  public static func draftsOpening(
    inDrafts: Bool, eventType: String, openBefore: String?, openAfter: String?
  ) -> String? {
    let fromRow = eventType == "tap" || eventType == "enter"
    if inDrafts && fromRow, let openAfter, openAfter != openBefore {
      return openAfter
    } else {
      return nil
    }
  }

  /// the drafts this device holds and where each stands.
  ///
  /// Every kept record is one: deleted when it is a delete or was thrown away here, else sending
  /// when it is being sent, else sent when its send went, else scheduled when its send was
  /// scheduled here, else a draft. A draft with no record is held only while thrown away (deleted),
  /// sending, sent or scheduled, so it is never a draft. Kept records come first in their order,
  /// then the rest, thrown away before sending before sent before scheduled, each once.
  public static func heldDraftStates(_ input: HeldDraftsInput) -> [HeldDraftState] {
    let thrown = Set(input.thrown)
    let sending = Set(input.sending)
    let scheduled = Set(input.scheduled)
    let sent = Set(input.sent)
    var seen = Set<String>()
    var held: [HeldDraftState] = []
    for record in input.kept where seen.insert(record.localId).inserted {
      let state: LocalDraftState =
        record.deleted || thrown.contains(record.localId)
        ? .deleted
        : sending.contains(record.localId)
          ? .sending
          : sent.contains(record.localId)
            ? .sent : scheduled.contains(record.localId) ? .scheduled : .draft
      held.append(HeldDraftState(localId: record.localId, state: state, kept: true))
    }
    for localId in input.thrown + input.sending + input.sent + input.scheduled
    where seen.insert(localId).inserted {
      let state: LocalDraftState =
        thrown.contains(localId)
        ? .deleted
        : sending.contains(localId) ? .sending : sent.contains(localId) ? .sent : .scheduled
      held.append(HeldDraftState(localId: localId, state: state, kept: false))
    }
    return held
  }
}
