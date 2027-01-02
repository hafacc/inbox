import Foundation
import InboxCore
import Observation

/// a message to open in the composer, and how it opens.
struct ComposeRequest: Identifiable {
  /// the message.
  var draft: Draft
  /// whether the schedule sheet opens at once.
  var schedule = false
  /// when its scheduled send goes, epoch milliseconds, while the Outbox holds one waiting.
  var scheduledAt: Int64?
  /// whether it opened from the saved copy of mail, offline, so Gmail must get it again.
  var fromSavedCopy = false
  /// whether the user changed anything since it first opened; once true it stays so, through
  /// parking, a discard taken back and opening again.
  var edited = false
  /// what is typed in each address field and not yet a recipient.
  var typed: [RecipientKind: String] = [:]
  /// whether the user chose Send without encryption; never saved with the draft.
  var unencrypted = false
  /// whether the Cc and Bcc rows show; nil to show them when the message has any.
  var showCopies: Bool?
  /// whether the quoted message is unfolded.
  var quoteOpen = false
  /// whether a scheduled send marks the thread done, once changed in Send's menu; nil for the
  /// setting's.
  var scheduleDone: Bool?
  /// each opening's own id, so the composer is drawn afresh for it.
  let id = UUID()
}

/// what the bar at the bottom says about sending, as Android's `SendNotice`.
enum SendNotice: Equatable {
  /// sending after the undo delay; undo until `until` (epoch milliseconds).
  case sending(outboxId: String, localId: String, until: Int64)
  /// scheduled for `sendAt` (epoch milliseconds), its thread `markedDone` or not; undo cancels it.
  case scheduled(outboxId: String, localId: String, sendAt: Int64, markedDone: Bool = false)
  /// gone.
  case sent
  /// didn't send; the Outbox shows why.
  case failed(String)
  /// a closed composer's draft was kept; a tap opens it again.
  case saved(localId: String)
  /// a draft was discarded; undo brings the composer back until the bar goes.
  case discarded(localId: String)
  /// anything else worth a line.
  case info(String)

  /// the line shown, as Android's `sendNoticeLabel`.
  func label(now: Int64) -> String {
    switch self {
    case .sending: "Sending…"
    case .scheduled(_, _, let sendAt, let markedDone):
      "Scheduled for \(TimeFormat.formatWakeTime(sendAt, now: now))"
        + (markedDone ? ", marked done" : "")
    case .sent: "Sent"
    case .failed(let text), .info(let text): text
    case .saved: "Saved to Drafts"
    case .discarded: "Draft discarded"
    }
  }
}

/// a message not sent yet (scheduled, going, retrying, blocked or failed) with what it is, for
/// the Outbox.
struct OutboxItem: Identifiable, Hashable {
  /// the outbox doc; for a held send, the one it will write.
  var doc: OutboxDoc
  /// the message's subject, when its draft is known.
  var subject: String?
  /// the message's recipients; for a Bcc copy, its one recipient.
  var to: [Person]
  /// one Bcc recipient's copy of an encrypted send.
  var bccCopy = false
  /// a send held on this device with no outbox doc yet.
  var held = false
  /// the held send's draft on this device.
  var localId: String?

  /// the outbox doc's id.
  var id: String { doc.id }
}

/// a draft this device holds as its thread shows it: being written, discarded, being sent or
/// scheduled.
struct LocalDraft: Hashable {
  /// the draft as the thread rules take it.
  var draft: LocalThreadDraft
  /// the thread it answers in; nil for a new message.
  var threadId: String?
  /// its first words.
  var snippet: String
  /// the Gmail thread its saved draft is in.
  var draftThreadId: String?
  /// its subject.
  var subject: String
  /// its recipients.
  var to: [Person]
  /// its Bcc recipients.
  var bcc: [Person] = []
  /// the outbox doc its send writes, written or to be.
  var outboxId: String?
  /// when its send waiting on the device goes, epoch milliseconds.
  var sendAt: Int64?
}

/// compose and send, as Android's `Sending`.
///
/// it holds the open composer, drafts (on the device, then Gmail), sends through the Outbox with
/// undo, and what the bar says about them. Main actor only; owned by `MailModel`.
///
/// A draft is kept on the device as it is typed (``autosave(_:edited:)``) and reaches Gmail at
/// the next ``flush()``. Send saves it with a send waiting on it (`PendingSend`); the flush saves
/// the draft to Gmail, then writes its outbox doc, due ``SendSuggest/undoSendDelayMs`` later for
/// Send. When that time comes and the doc is still as written, a send from a Gmail address goes
/// from this device itself (`DirectSend`); the server sends the rest.
@MainActor
@Observable
final class Sending {
  /// counts the composer's sends and schedules, which the screen confirms with haptics.
  private(set) var sent = 0
  /// the open composer, or nil.
  var composer: ComposeRequest?
  /// whether the open composer is parked: shrunk into the strip at the bottom of the screen,
  /// with what is under it usable.
  private(set) var parked = false
  /// files fetched for a composer's message (by its id on this device) not in it yet.
  private(set) var fetchedFiles: [String: [DraftAttachment]] = [:]
  /// how many of a composer's files (by its id on this device) are still being fetched.
  private(set) var fetching: [String: Int] = [:]
  /// the sending bar's message, or nil.
  private(set) var notice: SendNotice?
  /// drafts on the device, as last read.
  private(set) var stored: [StoredDraft] = []
  /// drafts on this device as their threads show them.
  private(set) var localDrafts: [LocalDraft] = []
  /// bumped when a send from this device went, so an open thread reads its messages again.
  private(set) var sentCount = 0
  private var remoteHeads: [String: (subject: String, to: [Person])] = [:]
  // gmail's drafts as last listed, and the drafts the Outbox held when they were.
  private var draftRefs: [GmailDraftRef] = []
  private var listedFor: Set<String> = []
  @ObservationIgnored private var listingFor: Set<String>?
  /// gmail's send-as addresses, confirmed or not, as last fetched.
  private(set) var sendAsList: [GmailSendAs] = []

  /// the session's mail, for the account and the outbox; set by it.
  @ObservationIgnored weak var mail: MailModel?
  /// whether the app is on screen; a send now goes from this device only then.
  @ObservationIgnored var onScreen: () -> Bool = { true }
  /// runs when something has to wait, so sending is tried again later, in the background too.
  @ObservationIgnored var onPending: (() -> Void)?
  /// the composer's message as it now stands, kept by the composer.
  @ObservationIgnored var liveDraft: Draft?
  /// whether the composer's message was changed since it first opened, kept by the composer.
  @ObservationIgnored var liveEdited = false
  /// runs when a scheduled send's messages were saved, so lists read again: until then its row
  /// holds the old copy as a draft.
  @ObservationIgnored var scheduledSaved: (() -> Void)?

  /// drafts on the device.
  @ObservationIgnored let drafts: DraftStore
  @ObservationIgnored private let backend: any MailBackend
  @ObservationIgnored private let encryption: Encryption
  @ObservationIgnored private var noticeTimer: Task<Void, Never>?
  @ObservationIgnored private var headsRequested: Set<String> = []
  @ObservationIgnored private var failuresShown: Set<String> = []
  @ObservationIgnored private var retriesShown: Set<String> = []
  @ObservationIgnored private var deleting: Set<String> = []
  // bcc copy docs written for each send, by send id, so undo finds them before the listener does.
  @ObservationIgnored private var copiesWritten: [String: [String: String]] = [:]
  // sends now this device wrote, by outbox id, to the sendAt it wrote, until undone or settled.
  @ObservationIgnored private var directSends: [String: Int64] = [:]
  // the threads sends marked done (Send & done), by outbox id, until the send goes or is undone:
  // undoing the send puts its thread back, and so does a failure of a send now (`undoable`).
  @ObservationIgnored private var sendDone: [String: (entry: UndoEntry, undoable: Bool)] = [:]
  // discarded composers, as they were, still in their undo window, by draft id on this device.
  @ObservationIgnored private var discarding:
    [String: (request: ComposeRequest, timer: Task<Void, Never>)] = [:]
  // sends now waiting for their undo window to end, to send from this device, by outbox id.
  @ObservationIgnored private var dueSends: [String: Task<Void, Never>] = [:]
  // set once the session ends: nothing more may reach the account's backend.
  @ObservationIgnored private var closed = false
  @ObservationIgnored private var flushRun: Task<Bool, Never>?
  @ObservationIgnored private var flushAgain = false
  @ObservationIgnored private var flushOnRead = false
  // drafts sent with undo (or by the app itself) whose send hasn't gone yet.
  @ObservationIgnored private var sendingLocal: Set<String> = []
  @ObservationIgnored private var sendingSeeded = false
  @ObservationIgnored private var persisting = false
  @ObservationIgnored private var fetchedIds: [String: Set<String>] = [:]
  // fetches of a composer's files still under way, by its id on this device.
  @ObservationIgnored private var fetchTasks: [String: [Task<Void, Never>]] = [:]
  // outbox docs of sends this device wrote this run that the outbox hasn't shown yet.
  @ObservationIgnored private var unheardDocs: Set<String> = []
  // gmail message ids of each draft's earlier saves this run, by draft id on this device: a thread
  // or row read before its last save still holds one.
  @ObservationIgnored private var formerMessageIds: [String: [String]] = [:]
  // drafts whose send from here went, this session, by draft id on this device: a thread, row or
  // Drafts listing read before still holds Gmail's copy of the draft, which shows nowhere.
  @ObservationIgnored private var sentHere: [String: LocalDraft] = [:]

  private static let noticeMs: Int64 = 5_000
  private static let maxDraftPages = 5
  /// said when a draft can't be opened offline.
  static let opensOnline = "This draft opens once you're back online."
  // what a failed send's message adds when it put back the thread it marked done.
  private static let threadBack = "The thread is back in your inbox."

  /// sending for the account of `backend`, encrypting through `encryption`.
  init(backend: any MailBackend, encryption: Encryption) {
    self.backend = backend
    self.encryption = encryption
    drafts = backend.draftStore
    drafts.persists = { [weak encryption] in encryption?.keepsComposerState ?? false }
  }

  private var docs: [OutboxDoc] { mail?.account.outbox ?? [] }

  /// addresses the user can send from: the @hafa.cc address once it is active, then Gmail's
  /// verified send-as list (`SenderList.senders`).
  var senders: [Person] {
    let account = mail?.account
    let active = account?.addressActive == true ? account?.hafaAddress : nil
    return SenderList.senders(sendAsList, accountEmail: backend.email, activeAddress: active)
      .map { Person(name: $0.name, email: $0.email) }
  }

  /// the address mail goes from unless a draft names its own, as Android's `defaultFrom`: the
  /// sender picked in Settings, else Gmail's default, else the first sender.
  var defaultFrom: Person {
    let picked = SenderList.defaultSender(
      senders.map(\.mailbox), sendAs: sendAsList,
      savedDefault: mail?.account.settings.sendAsDefault)
    return picked.map(Person.init) ?? Person(name: "", email: backend.email)
  }

  /// fetch Gmail's send-as addresses again now.
  func reloadSendAs() async {
    take(sendAs: await backend.sendAs())
  }

  /// where Gmail's send-as addresses are kept on the device, as Android keeps them, so a message
  /// started before they are fetched again goes from the right address.
  static let sendAsKey = "sendAs"

  // the send-as list as kept, with the account it is for.
  private struct KeptSendAs: Codable {
    var account: String
    var list: [GmailSendAs]
  }

  private func keptSendAs() -> [GmailSendAs] {
    guard let data = UserDefaults.standard.data(forKey: Self.sendAsKey),
      let kept = try? JSONDecoder().decode(KeptSendAs.self, from: data),
      kept.account == backend.email
    else { return [] }
    return kept.list
  }

  // a fetch that failed gives an empty list, which leaves the last one.
  private func take(sendAs list: [GmailSendAs]) {
    guard !list.isEmpty, !closed else { return }
    sendAsList = list
    if let data = try? JSONEncoder().encode(KeptSendAs(account: backend.email, list: list)) {
      UserDefaults.standard.set(data, forKey: Self.sendAsKey)
    }
  }

  private var defaultSender: Person { defaultFrom }

  private var online: Bool { !(mail?.offline ?? false) }

  /// read the device's drafts and Gmail's send-as addresses.
  func start() {
    sendAsList = keptSendAs()
    Task {
      await drafts.ready()
      refreshLocal()
      dropGoneSends()
      requestFlush()
    }
    Task { take(sendAs: await backend.sendAs()) }
  }

  /// back online or on screen: delete sent docs whose time is up.
  func refresh() {
    let now = Date().epochMs
    for doc in docs where Outbox.readyToDelete(doc, now: now) { deleteDoc(doc.id) }
    if sendAsList.isEmpty { Task { take(sendAs: await backend.sendAs()) } }
    listDraftsIfNeeded()
  }

  /// take the account as it now stands: the outbox's changes, and drafts kept in memory written
  /// down once they may be.
  func accountChanged() {
    onOutbox(docs)
    dropGoneSends()
    publishLocal()
    listDraftsIfNeeded()
    let persists = encryption.keepsComposerState
    if persists && !persisting { drafts.persistMemory() }
    persisting = persists
    if flushOnRead && readyToFlush() {
      flushOnRead = false
      requestFlush()
    }
  }

  /// the device was unlocked: drafts the Keychain hid at launch are read and go.
  func deviceUnlocked() {
    Task {
      await drafts.ready()
      guard !closed else { return }
      refreshLocal()
      dropGoneSends()
      requestFlush()
    }
  }

  /// whether encryption is available to the account is now known: drafts waiting for it go.
  func availabilityKnown() {
    if flushOnRead && readyToFlush() {
      flushOnRead = false
      requestFlush()
    }
  }

  /// encrypted mail was unlocked here: drafts waiting for it go.
  func unlocked() {
    drafts.persistMemory()
    requestFlush()
  }

  private func show(notice next: SendNotice?) {
    notice = next
    noticeTimer?.cancel()
    guard let next else { return }
    let wait: Int64 =
      switch next {
      case .sending(_, _, let until): until - Date().epochMs
      case .failed: 2 * Self.noticeMs
      default: Self.noticeMs
      }
    noticeTimer = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(max(0, wait)))
      guard !Task.isCancelled, let self, self.notice == next else { return }
      self.notice = nil
    }
  }

  /// show `text` in the bar, from any screen.
  func showNotice(_ text: String) {
    show(notice: .info(text))
  }

  /// hide the bar.
  func dismissNotice() {
    show(notice: nil)
  }

  private func refreshLocal() {
    stored = drafts.all
    if !sendingSeeded {
      sendingSeeded = true
      sendingLocal.formUnion(stored.filter { $0.pendingSend?.now == true }.map(\.localId))
    }
    publishLocal()
  }

  // each draft the device keeps by its outbox doc, written or to be.
  private var localByOutbox: [String: Draft] {
    var byOutbox: [String: Draft] = [:]
    for draft in stored {
      if let id = draft.draft.outboxId ?? draft.pendingSend?.outboxId { byOutbox[id] = draft.draft }
    }
    return byOutbox
  }

  private var queuedSends: [StoredDraft] { stored.filter { $0.pendingSend != nil && !$0.deleted } }

  private func localDraft(
    _ draft: Draft, _ state: LocalDraftState, updatedAt: Int64, pending: PendingSend? = nil
  ) -> LocalDraft {
    LocalDraft(
      draft: LocalThreadDraft(
        localId: draft.localId, messageId: draft.messageId,
        formerMessageIds: formerMessageIds[draft.localId] ?? [], state: state,
        updatedAt: updatedAt),
      threadId: draft.threadId, snippet: ThreadDrafts.draftSnippet(draft.body),
      draftThreadId: draft.draftThreadId, subject: draft.subject, to: draft.to,
      bcc: draft.bcc, outboxId: draft.outboxId ?? pending?.outboxId, sendAt: pending?.sendAt)
  }

  // whether a kept draft's send is scheduled from here: waiting on the device, or its outbox doc
  // written and not heard back yet, or in the outbox. A sent doc counts until its draft is dropped
  // here, so the draft never shows as one in between. A send with undo counts as sending instead.
  private func scheduledHere(_ draft: StoredDraft) -> Bool {
    if draft.deleted {
      return false
    } else if let pending = draft.pendingSend {
      return !pending.now
    } else if let outboxId = draft.draft.outboxId {
      return unheardDocs.contains(outboxId) || docs.contains { $0.id == outboxId }
    } else {
      return false
    }
  }

  // a discard in its undo window already takes the draft out of its thread.
  private func publishLocal() {
    let byId = Dictionary(stored.map { ($0.localId, $0) }, uniquingKeysWith: { first, _ in first })
    let held = ThreadDrafts.heldDraftStates(
      HeldDraftsInput(
        kept: stored.map { KeptDraftRecord(localId: $0.localId, deleted: $0.deleted) },
        thrown: Array(discarding.keys).sorted(), sending: Array(sendingLocal).sorted(),
        scheduled: stored.filter(scheduledHere).map(\.localId),
        sent: Array(sentHere.keys).sorted()))
    let next: [LocalDraft] = held.compactMap { entry in
      if let draft = byId[entry.localId] {
        localDraft(draft.draft, entry.state, updatedAt: draft.updatedAt, pending: draft.pendingSend)
      } else if entry.state == .deleted, let thrown = discarding[entry.localId] {
        localDraft(thrown.request.draft, entry.state, updatedAt: 0)
      } else {
        sentHere[entry.localId]
      }
    }
    // set only on a change, as the outbox's every change publishes.
    if next != localDrafts { localDrafts = next }
  }

  /// everything not sent yet: failed first, then blocked, then what's going out or retrying
  /// (sends held on this device among them), then scheduled sends, each soonest first.
  var outboxItems: [OutboxItem] {
    let docs = docs
    let local = localByOutbox
    let queued = queuedSends
    let heldIds = Set(
      OutboxHeld.heldSendIds(
        queued.map {
          QueuedSend(localId: $0.localId, outboxId: $0.pendingSend?.outboxId, docWritten: false)
        }, docIds: docs.map(\.id)))
    var items: [(item: OutboxItem, group: Int)] = []
    for draft in queued where heldIds.contains(draft.localId) {
      guard let pending = draft.pendingSend else { continue }
      let content = draft.draft
      let doc = OutboxDoc(
        id: pending.outboxId, draftId: "", from: (content.from ?? defaultSender).email,
        threadId: content.threadId, sendAt: pending.sendAt, chosenAt: pending.chosenAt)
      let to = content.to + content.cc
      items.append(
        (
          OutboxItem(
            doc: doc, subject: content.subject, to: to.isEmpty ? content.bcc : to, held: true,
            localId: content.localId), pending.now ? 2 : 3
        ))
    }
    for doc in docs where doc.status != .sent {
      let head = remoteHeads[doc.draftId]
      let copy = OutboxCopies.isCopyId(doc.id)
      let draft = local[OutboxCopies.baseOutboxId(doc.id)]
      let group =
        doc.status == .failed ? 0 : doc.status == .blocked ? 1 : doc.inFlight ? 2 : 3
      items.append(
        (
          OutboxItem(
            doc: doc, subject: draft?.subject ?? head?.subject,
            to: (copy ? nil : draft?.to) ?? head?.to ?? [], bccCopy: copy), group
        ))
    }
    return items.sorted { left, right in
      left.group != right.group
        ? left.group < right.group : left.item.doc.sendAt < right.item.doc.sendAt
    }.map(\.item)
  }

  /// drafts this device is sending: queued with a send, or held by an outbox doc not yet sent (or
  /// just written and not heard back yet) whose draft is kept here.
  var sendingDrafts: [SendingDraft] {
    let pending = Set(docs.filter { $0.status != .sent }.map(\.id)).union(unheardDocs)
    let queued = queuedSends
    let queuedIds = Set(queued.map(\.localId))
    let held = localByOutbox.filter { pending.contains($0.key) }.values.filter {
      !queuedIds.contains($0.localId)
    }
    return (queued.map(\.draft) + held).map {
      SendingDraft(
        draftId: $0.draftId, messageId: $0.messageId, threadId: $0.threadId ?? $0.draftThreadId)
    }
  }

  private var draftDocs: [OutboxDraftDoc] {
    docs.map {
      OutboxDraftDoc(draftId: $0.draftId, status: $0.status.rawValue, threadId: $0.threadId)
    }
  }

  /// which of Gmail's drafts the Outbox holds (`OutboxDrafts.outboxDrafts`), from Gmail's drafts
  /// as last listed, the outbox and this device's sends.
  var outboxDraftSet: OutboxDraftSet {
    OutboxDrafts.outboxDrafts(
      draftRefs, docs: draftDocs, sending: sendingDrafts, listedFor: listedFor)
  }

  // lists Gmail's drafts again when the drafts the Outbox holds changed since the last listing, so
  // a held draft's message and thread are known.
  private func listDraftsIfNeeded() {
    let held = OutboxDrafts.outboxDraftIds(draftDocs)
    guard held != listedFor, held != listingFor, mail?.account.outboxLoaded == true else { return }
    listingFor = held
    Task {
      var refs: [GmailDraftRef] = []
      var pageToken: String?
      do {
        for _ in 0..<Self.maxDraftPages {
          let page = try await backend.draftPage(pageToken: pageToken)
          refs += page.refs
          guard let next = page.next else { break }
          pageToken = next
        }
        draftRefs = refs
        listedFor = held
        listingFor = nil
        // the outbox may have changed meanwhile.
        listDraftsIfNeeded()
      } catch {
        // tried again at the outbox's next change.
        listingFor = nil
      }
    }
  }

  // whether the draft an outbox doc sends is going out or being retried, so it mustn't change.
  private func isLocked(_ outboxId: String?) -> Bool {
    docs.first { $0.id == outboxId }?.inFlight == true
  }

  /// the outbox doc a composer's send is under way on (going out or retrying), when it is.
  func inFlightDoc(_ outboxId: String?) -> OutboxDoc? {
    docs.first { $0.id == outboxId && $0.inFlight }
  }

  private func waitingDoc(_ outboxId: String?) -> OutboxDoc? {
    docs.first { $0.id == outboxId && $0.status == .waiting }
  }

  private func outboxFor(_ draftId: String) -> OutboxDoc? {
    docs.first { $0.draftId == draftId && $0.status != .sent }
  }

  /// the outbox doc of the send whose Gmail draft is `draftId`, while not sent.
  func scheduledDoc(_ draftId: String?) -> OutboxDoc? {
    docs.first { $0.draftId == draftId && $0.status != .sent && !OutboxCopies.isCopyId($0.id) }
  }

  /// the outbox doc `outboxId`, while not sent.
  func scheduledDoc(outboxId: String?) -> OutboxDoc? {
    docs.first { $0.id == outboxId && $0.status != .sent }
  }

  private func sendDocs(_ sendId: String) -> [OutboxDoc] {
    docs.filter { OutboxCopies.baseOutboxId($0.id) == sendId }
  }

  private func deleteDoc(_ id: String) {
    guard deleting.insert(id).inserted else { return }
    backend.deleteOutbox(id: id)
  }

  // whether every doc of the send `sendId` has gone.
  private func sendFinished(_ sendId: String) -> Bool {
    let group = sendDocs(sendId)
    return !group.isEmpty && group.allSatisfy { $0.status == .sent }
  }

  private func onOutbox(_ docs: [OutboxDoc]) {
    let now = Date().epochMs
    let tracked: String? =
      switch notice {
      case .sending(let outboxId, _, _), .scheduled(let outboxId, _, _, _): outboxId
      default: nil
      }
    let local = localByOutbox
    for doc in docs {
      switch doc.status {
      case .sent:
        if doc.id == tracked { show(notice: .sent) }
        sendDone[doc.id] = nil
        let sendId = OutboxCopies.baseOutboxId(doc.id)
        // an encrypted send's draft stays until its Bcc copies have gone too.
        if let draft = local[sendId], sendFinished(sendId), let kept = drafts.get(draft.localId) {
          if sendingLocal.remove(draft.localId) != nil { sentCount += 1 }
          sentHere[draft.localId] = localDraft(
            kept.draft, .sent, updatedAt: now, pending: kept.pendingSend)
          drafts.remove(draft.localId)
          refreshLocal()
        }
        if Outbox.readyToDelete(doc, now: now) { deleteDoc(doc.id) }
      case .failed:
        stopSending(doc.id)
        let back = putBackDone(doc.id)
        if failuresShown.insert(doc.id).inserted {
          show(notice: .failed(Outbox.failureText(doc.errorCode, doc.errorMessage) + back))
        }
      case .retrying:
        if doc.id == tracked && retriesShown.insert(doc.id).inserted {
          show(notice: .info(Outbox.retryingText(doc.nextAttemptAt)))
        }
      case .blocked:
        stopSending(doc.id)
        if doc.id == tracked && retriesShown.insert(doc.id).inserted {
          show(notice: .info("Not sent yet. \(Outbox.blockedText(doc.blockedOn))."))
        }
      case .waiting, .sending:
        break
      }
      if local[doc.id] == nil && remoteHeads[doc.draftId] == nil
        && headsRequested.insert(doc.draftId).inserted
      {
        Task { await fetchHead(doc.draftId) }
      }
    }
  }

  // drops the kept drafts whose send went (or was canceled) elsewhere before this device saw it
  // (`OutboxHeld.goneSendDrafts`), but the one open in the composer.
  private func dropGoneSends() {
    guard mail?.account.outboxLoaded == true else { return }
    let docIds = docs.map(\.id)
    unheardDocs.subtract(docIds.map(OutboxCopies.baseOutboxId))
    let kept = drafts.all.map {
      KeptSendDraft(
        localId: $0.localId, outboxId: $0.draft.outboxId, sendWaiting: $0.pendingSend != nil,
        dirty: $0.dirty, deleted: $0.deleted)
    }
    let gone = OutboxHeld.goneSendDrafts(kept, docIds: docIds, unheard: unheardDocs)
      .filter { $0 != composer?.draft.localId }
    guard !gone.isEmpty else { return }
    for localId in gone {
      sendingLocal.remove(localId)
      drafts.remove(localId)
    }
    refreshLocal()
  }

  // a send that didn't go shows as its draft again.
  private func stopSending(_ outboxId: String) {
    guard let localId = localByOutbox[OutboxCopies.baseOutboxId(outboxId)]?.localId else { return }
    if sendingLocal.remove(localId) != nil { publishLocal() }
  }

  private func fetchHead(_ draftId: String) async {
    do {
      let headers = try await backend.draftHeaders(id: draftId).headers
      func header(_ name: String) -> String? {
        headers.first { $0.name.lowercased() == name.lowercased() }?.value
      }
      // a Bcc copy has no To outside: its one recipient is in Bcc.
      let to = PeopleFormat.parseAddressList(header("To"))
      remoteHeads[draftId] = (
        header("Subject") ?? "", to.isEmpty ? PeopleFormat.parseAddressList(header("Bcc")) : to
      )
    } catch {
      headsRequested.remove(draftId)
    }
  }

  private func newLocalId() -> String {
    "d" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
  }

  private static func newOutboxId() -> String {
    UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
  }

  /// open a composer for a new message.
  func composeNew(to: [Person] = []) {
    show(ComposeRequest(draft: Draft(from: defaultFrom, to: to, localId: newLocalId())))
  }

  /// open a composer for a new message another app asked for, as Android's `composeFrom`.
  ///
  /// it takes the recipients, subject and body of `prefill`, with `files` attached as they are
  /// read; `done` runs once every file is in or left out.
  func composeFrom(
    _ prefill: ComposePrefill, files: [SharedFile], done: @escaping @MainActor () -> Void
  ) {
    let draft = Draft(
      from: defaultFrom, to: prefill.to.map(Person.init), cc: prefill.cc.map(Person.init),
      bcc: prefill.bcc.map(Person.init), subject: prefill.subject, body: prefill.body,
      localId: newLocalId())
    // a message already being written is kept as a draft, as closing it would.
    show(ComposeRequest(draft: draft))
    let localId = draft.localId
    if !files.isEmpty { fetching[localId, default: 0] += files.count }
    trackFetch(localId) { [self] in
      for file in files {
        switch await Task.detached(operation: { SharedRead(file) }).value {
        case .read(let attachment): fetchedFiles[localId, default: []].append(attachment)
        case .overLimit: show(notice: .info("\(file.name) is over Gmail's 35 MB limit."))
        case .unreadable: show(notice: .info("Couldn't add \(file.name)"))
        }
        fetched(localId)
      }
      done()
    }
  }

  /// open `request` in the composer as it is.
  func open(_ request: ComposeRequest) {
    show(request)
  }

  /// answer `message` of `threadId` in the composer (a reply, reply all or forward, by `kind`); a
  /// reply or forward this device already started in that thread opens again as it was.
  func answer(_ kind: ComposeKind, to message: MailMessage, threadId: String) {
    // a reply to this thread parked in the strip opens again, before its draft is saved.
    if parked, let current = composer?.draft, current.threadId == threadId,
      DraftReading.mode(subject: current.subject, inReplyTo: current.inReplyTo) != .new
    {
      unpark()
    } else if let kept = keptAnswer([threadId]) {
      keepFromDiscard(kept.localId)
      show(ComposeRequest(draft: kept.draft))
    } else if let mail {
      var draft = mail.answer(kind, to: message, threadId: threadId)
      draft.localId = newLocalId()
      show(ComposeRequest(draft: draft))
      fetchFiles(kind, of: message, for: draft.localId)
    }
  }

  // a forward's attachments, and the inline images a reply's quote shows (attached again under
  // the same Content-IDs), fetched into the composer.
  private func fetchFiles(_ kind: ComposeKind, of message: MailMessage, for localId: String) {
    guard let mail else { return }
    let backend = backend
    switch kind {
    case .forward:
      for attachment in message.body.attachments {
        fetchFile(attachment.filename, for: localId) {
          DraftAttachment(
            filename: attachment.filename,
            mimeType: attachment.mimeType.isEmpty
              ? "application/octet-stream" : attachment.mimeType,
            data: try await mail.attachmentData(messageId: message.id, attachment: attachment))
        }
      }
    case .reply, .replyAll:
      for contentId in Compose.quotedContentIds(message.body.html) {
        guard let part = message.body.inline.first(where: { $0.contentId == contentId }) else {
          continue
        }
        let subtype = part.mimeType.split(separator: "/", maxSplits: 1).dropFirst().first ?? "img"
        let filename = "image.\(subtype)"
        fetchFile(filename, for: localId) {
          var base64 = part.data
          if base64 == nil, let attachmentId = part.attachmentId {
            base64 = try await backend.attachment(messageId: message.id, attachmentId: attachmentId)
          }
          guard let base64 else { throw URLError(.zeroByteResource) }
          return DraftAttachment(
            filename: filename, mimeType: part.mimeType, data: Data(Mime.decodeBase64Url(base64)),
            contentId: contentId)
        }
      }
    case .new:
      break
    }
  }

  private func fetchFile(
    _ filename: String, for localId: String, _ file: @escaping () async throws -> DraftAttachment
  ) {
    fetching[localId, default: 0] += 1
    trackFetch(localId) {
      do {
        let fetched = try await file()
        self.fetchedFiles[localId, default: []].append(fetched)
      } catch {
        self.show(notice: .info("Couldn't get \(filename)."))
      }
      self.fetched(localId)
    }
  }

  // runs `work`, which fetches files for the composer's message `localId`, as one of its fetches.
  private func trackFetch(_ localId: String, _ work: @escaping @MainActor () async -> Void) {
    fetchTasks[localId, default: []].append(Task { await work() })
  }

  // counts one file of the composer's message `localId` as in or left out.
  private func fetched(_ localId: String) {
    let left = (fetching[localId] ?? 1) - 1
    fetching[localId] = left > 0 ? left : nil
    if left <= 0 { fetchTasks[localId] = nil }
  }

  // waits for the files still being fetched for the composer's message `localId`.
  private func fetchesDone(_ localId: String) async {
    while let tasks = fetchTasks.removeValue(forKey: localId) {
      for task in tasks { await task.value }
    }
  }

  // `draft` with `files` it doesn't hold yet, fetched for it but not taken into the composer.
  private static func withFiles(_ draft: Draft, _ files: [DraftAttachment]) -> Draft {
    let have = Set(draft.attachments.map(\.id))
    var merged = draft
    merged.attachments += files.filter { file in !have.contains(file.id) }
    return merged
  }

  /// the files fetched for the composer's message `localId` since last taken, for it to add.
  func takeFetched(_ localId: String) -> [DraftAttachment] {
    let files = fetchedFiles.removeValue(forKey: localId) ?? []
    fetchedIds[localId, default: []].formUnion(files.map(\.id))
    return files
  }

  /// the ids of the files fetched into the composer's message `localId`, which aren't edits.
  func fetchedIds(_ localId: String) -> Set<String> {
    fetchedIds[localId] ?? []
  }

  /// the reply or forward already started on this device in `threadId` and not on its way, the
  /// newest; nil when none.
  func startedAnswer(inThread threadId: String) -> Draft? {
    keptAnswer([threadId]).map { kept in
      keepFromDiscard(kept.localId)
      return kept.draft
    }
  }

  // a reply or forward in one of `threadIds` already started on this device and not on its way,
  // the newest.
  private func keptAnswer(_ threadIds: Set<String>) -> StoredDraft? {
    drafts.all.last { draft in
      draft.draft.threadId.map(threadIds.contains) == true && !draft.deleted
        && draft.pendingSend == nil && draft.draft.outboxId == nil
    }
  }

  // opened again while its discard could still be undone: it stays, and the undo goes.
  private func keepFromDiscard(_ localId: String) {
    guard let thrown = discarding.removeValue(forKey: localId) else { return }
    thrown.timer.cancel()
    publishLocal()
    if notice == .discarded(localId: localId) { show(notice: nil) }
  }

  // reopens a draft kept on this device, as the send `outboxDoc` holds when given.
  @discardableResult
  private func openLocal(_ localId: String, outboxDoc: OutboxDoc? = nil) -> Bool {
    keepFromDiscard(localId)
    guard let kept = drafts.get(localId), !kept.deleted else { return false }
    var request = ComposeRequest(draft: kept.draft)
    if request.draft.outboxId == nil {
      request.draft.outboxId = (outboxDoc ?? kept.draft.draftId.flatMap(outboxFor))?.id
    }
    if let outboxDoc {
      request.draft.outboxId = outboxDoc.id
      request.scheduledAt = outboxDoc.sendAt
    }
    show(request)
    return true
  }

  /// open a Gmail draft in the composer: this device's copy if it has one, else Gmail's; a send
  /// the Outbox holds opens as that send (sending again reschedules it).
  func openDraft(_ draftId: String, outboxDoc given: OutboxDoc? = nil) async {
    if parked, composer?.draft.draftId == draftId || liveDraft?.draftId == draftId {
      unpark()
      return
    }
    let outboxDoc = given ?? outboxFor(draftId)
    await drafts.ready()
    if let local = drafts.all.first(where: { $0.draft.draftId == draftId && !$0.deleted }) {
      openLocal(local.localId, outboxDoc: outboxDoc)
      return
    }
    do {
      var draft = try await backend.draft(id: draftId)
      draft.localId = newLocalId()
      // an encrypted send's main draft has no Bcc; its recipients are in the copies' drafts.
      if let outboxDoc {
        let copies = try await copiesBcc(sendCopies(outboxDoc.id))
        if !copies.isEmpty {
          draft.bcc = OutboxCopies.restoredBcc(draft.bcc.map(\.mailbox), copies).map(Person.init)
        }
      }
      draft.outboxId = outboxDoc?.id
      // gmail saves a draft from an @hafa.cc address it can't send from as from its own address.
      if let from = outboxDoc?.from, !from.isEmpty {
        draft.from = Person(name: draft.from?.name ?? "", email: from)
      }
      show(ComposeRequest(draft: draft, scheduledAt: outboxDoc?.sendAt))
    } catch {
      if backend.isOffline(error) {
        openSaved(draftId: draftId)
      } else {
        showNotice(openFailedText(error))
      }
    }
  }

  private func openFailedText(_ error: Error) -> String {
    if error is MailLockedError {
      "Unlock encrypted mail to open this draft."
    } else if backend.isOffline(error) {
      Self.opensOnline
    } else {
      "Couldn't open the draft."
    }
  }

  // opens a draft while Gmail can't be reached: this device's own copy when it has one, else
  // says it opens once back online.
  private func openSaved(
    draftId: String? = nil, messageId: String? = nil, threadIds: Set<String> = []
  ) {
    let local = drafts.all.last { draft in
      !draft.deleted
        && ((draftId != nil && draft.draft.draftId == draftId)
          || (messageId != nil && draft.draft.messageId == messageId)
          || draft.draft.threadId.map(threadIds.contains) == true
          || draft.draft.draftThreadId.map(threadIds.contains) == true)
    }
    if let local, openLocal(local.localId) { return }
    showNotice(Self.opensOnline)
  }

  // a send's Bcc copies, doc id to draft id, those this device wrote but hasn't seen yet too.
  private func sendCopies(_ sendId: String) -> [String: String] {
    var copies: [String: String] = [:]
    for doc in sendDocs(sendId) where OutboxCopies.isCopyId(doc.id) { copies[doc.id] = doc.draftId }
    copies.merge(copiesWritten[sendId] ?? [:]) { _, written in written }
    return copies
  }

  // a copy draft's outer Bcc, read without decrypting; none when the draft is gone, and throws
  // when it can't be read, so a recipient is never taken for removed.
  private static func copyBcc(_ backend: any MailBackend, draftId: String) async throws
    -> [Mailbox]
  {
    do {
      let headers = try await backend.draftHeaders(id: draftId).headers
      return PeopleFormat.parseAddressList(
        headers.first { $0.name.lowercased() == "bcc" }?.value
      ).map(\.mailbox)
    } catch let error as GoogleAPIError where error.isNotFound {
      return []
    }
  }

  // an encrypted send's Bcc copies with their recipients, from their drafts' outer Bcc headers.
  private func copiesBcc(_ copies: [String: String]) async throws -> [OutboxCopies.CopyRecipients] {
    var found: [OutboxCopies.CopyRecipients] = []
    for (docId, draftId) in copies {
      found.append(
        OutboxCopies.CopyRecipients(
          id: docId, bcc: try await Self.copyBcc(backend, draftId: draftId)))
    }
    return found
  }

  // puts a canceled split send's Bcc list back into its draft's outer Bcc without decrypting it
  // (docs/compose-contract.md); false when the draft couldn't be saved.
  private static func restoreBcc(
    _ backend: any MailBackend, draftId: String, copies: [OutboxCopies.CopyRecipients]
  ) async -> Bool {
    do {
      let headers = try await backend.draftHeaders(id: draftId).headers
      let own = PeopleFormat.parseAddressList(
        headers.first { $0.name.lowercased() == "bcc" }?.value)
      let bcc = OutboxCopies.restoredBcc(own.map(\.mailbox), copies)
      try await backend.setDraftBcc(id: draftId, bcc: bcc.map(Person.init))
      return true
    } catch let error as GoogleAPIError where error.isNotFound {
      return true
    } catch {
      return false
    }
  }

  // undo and cancel take back every doc of a send, and the copies' drafts with them. With
  // `restore` (no copy of the draft on this device to save again whole), the copies' recipients go
  // back into the main draft's Bcc first; the copies' drafts stay when that fails, as they still
  // name them.
  private func withdraw(_ sendId: String, restore: Bool) {
    directSends[sendId] = nil
    dueSends.removeValue(forKey: sendId)?.cancel()
    unheardDocs.remove(sendId)
    let mainDraftId = sendDocs(sendId).first { $0.id == sendId }?.draftId
    let copies = sendCopies(sendId)
    copiesWritten[sendId] = nil
    backend.deleteOutbox(id: sendId)
    for docId in copies.keys { backend.deleteOutbox(id: docId) }
    guard !copies.isEmpty else { return }
    let backend = backend
    Task {
      var deletable = Array(copies.values)
      if restore {
        // a copy that can't be read stays in Drafts, where its recipient still is.
        var found: [OutboxCopies.CopyRecipients] = []
        deletable = []
        for (docId, draftId) in copies {
          guard let bcc = try? await Self.copyBcc(backend, draftId: draftId) else { continue }
          found.append(OutboxCopies.CopyRecipients(id: docId, bcc: bcc))
          deletable.append(draftId)
        }
        guard let mainDraftId,
          await Self.restoreBcc(backend, draftId: mainDraftId, copies: found)
        else { return }
      }
      for draftId in deletable { try? await backend.deleteDraft(id: draftId) }
    }
  }

  // takes back send `sendId` (when given) and changes draft `localId` by `change` in one step.
  @discardableResult
  private func withdrawHeld(
    _ localId: String, _ sendId: String?, _ change: (StoredDraft?) -> StoredDraft?
  ) -> StoredDraft? {
    if let sendId { withdraw(sendId, restore: drafts.get(localId) == nil) }
    return drafts.update(localId, change)
  }

  // a draft with its send taken back: saved again whole, so an encrypted send's main draft gets
  // its Bcc list back.
  private static func unsent(_ draft: StoredDraft?) -> StoredDraft? {
    guard var draft else { return nil }
    draft.pendingSend = nil
    draft.dirty = true
    draft.draft.outboxId = nil
    return draft
  }

  /// open a draft shown in a thread: this device's copy, else Gmail's.
  func openLocalDraft(_ localId: String) {
    let kept = drafts.get(localId)?.draft
    guard !openLocal(localId) else { return }
    Task {
      if let draftId = kept?.draftId {
        await openDraft(draftId)
      } else if let messageId = kept?.messageId {
        await openDraftMessage(messageId)
      }
    }
  }

  /// open the draft whose Gmail message is `messageId` (a draft shown in a thread).
  func openDraftMessage(_ messageId: String) async {
    await findAndOpenDraft(
      onMissing: {}, offline: { self.openSaved(messageId: messageId) },
      matches: { $0.messageId == messageId })
  }

  /// open the draft of a row in Drafts, its Gmail threads `threadIds`; `onMissing` when it has
  /// none left.
  func openThreadDraft(_ threadIds: Set<String>, onMissing: @escaping () -> Void) async {
    await drafts.ready()
    await findAndOpenDraft(
      onMissing: onMissing, offline: { self.openSaved(threadIds: threadIds) },
      matches: { threadIds.contains($0.threadId) })
  }

  private func findAndOpenDraft(
    onMissing: () -> Void, offline: () -> Void, matches: (GmailDraftRef) -> Bool
  ) async {
    do {
      var pageToken: String?
      for _ in 0..<Self.maxDraftPages {
        let page = try await backend.draftPage(pageToken: pageToken)
        // drafts.list is newest first.
        if let found = page.refs.first(where: matches) {
          await openDraft(found.draftId)
          return
        }
        guard let next = page.next else { break }
        pageToken = next
      }
      onMissing()
    } catch {
      if backend.isOffline(error) { offline() } else { showNotice(openFailedText(error)) }
    }
  }

  // a scheduled send opened and left as it was: saving it would rebuild its messages for nothing.
  private func untouchedSchedule(_ draft: Draft, edited: Bool) -> Bool {
    draft.outboxId != nil && !edited
  }

  /// save `draft`, what's typed (the composer waits 1.5 s after typing stops); Gmail gets it at
  /// the next flush.
  func autosave(_ draft: Draft, edited: Bool) {
    // a save timer that ends after Send or Discard took the composer down saves nothing.
    guard composer?.draft.localId == draft.localId else { return }
    if isLocked(draft.outboxId) || untouchedSchedule(draft, edited: edited) { return }
    // saved before its files are in, Gmail's draft would lose them. An open composer saves again
    // as they arrive; a parked one is saved here once they are in.
    if fetching[draft.localId] != nil {
      let localId = draft.localId
      Task {
        await fetchesDone(localId)
        guard parked, let live = liveDraft, live.localId == localId else { return }
        autosave(Self.withFiles(live, fetchedFiles[localId] ?? []), edited: liveEdited)
      }
      return
    }
    let draftId = drafts.get(draft.localId)?.draft.draftId ?? draft.draftId
    if draft.isEmpty && draftId == nil { return }
    drafts.save(draft)
    refreshLocal()
    requestFlush()
  }

  /// whether the composer holds a scheduled send the user changed, so closing it saves the send's
  /// messages again.
  func editsSchedule(_ draft: Draft, edited: Bool) -> Bool {
    edited && waitingDoc(draft.outboxId) != nil
  }

  // shows `request` in the composer, keeping a different message open or parked there as a draft
  // first; the parked message itself opening again just comes back.
  private func show(_ request: ComposeRequest) {
    if parked, composer?.draft.localId == request.draft.localId {
      unpark()
      return
    }
    parked = false
    if let current = composer, current.draft.localId != request.draft.localId {
      closeComposer()
    }
    liveDraft = request.draft
    liveEdited = request.edited
    composer = request
  }

  private func takeDown(_ draft: Draft) {
    if composer?.draft.localId == draft.localId {
      composer = nil
      liveDraft = nil
      liveEdited = false
      parked = false
      fetchedFiles[draft.localId] = nil
    }
  }

  /// park the open composer, as it now stands (`request`: its message, edits, typing and
  /// choices), in the strip at the bottom of the screen, keeping its draft on the device now.
  func park(_ request: ComposeRequest) {
    guard composer?.draft.localId == request.draft.localId else { return }
    autosave(request.draft, edited: request.edited)
    var kept = request
    kept.schedule = false
    composer = kept
    liveDraft = kept.draft
    liveEdited = kept.edited
    parked = true
  }

  /// park the open composer as it last kept its message (`liveDraft`), as a swipe down on it does;
  /// the composer then parks itself again with its typing and choices as it goes.
  func parkOpen() {
    guard var request = composer, !parked else { return }
    if let live = liveDraft, live.localId == request.draft.localId {
      request.draft = live
      request.edited = liveEdited
    }
    park(request)
  }

  /// open the parked composer again as it was.
  func unpark() {
    parked = false
  }

  /// close the open composer (parked or not) as it now stands, keeping what's typed as a draft
  /// unless there's nothing.
  func closeComposer() {
    guard let current = composer else { return }
    let live = liveDraft?.localId == current.draft.localId ? liveDraft : nil
    close(live ?? current.draft, edited: live == nil ? current.edited : liveEdited)
  }

  /// close the composer, keeping what's typed as a draft unless there's nothing.
  func close(_ draft: Draft, edited: Bool) {
    let untaken = fetchedFiles[draft.localId] ?? []
    takeDown(draft)
    if isLocked(draft.outboxId) || untouchedSchedule(draft, edited: edited) { return }
    let localId = draft.localId
    if fetching[localId] != nil {
      // saved before its files are in, Gmail's draft would lose them; a file that can't be
      // fetched stays out.
      Task {
        await fetchesDone(localId)
        keepClosed(
          Self.withFiles(draft, untaken + (fetchedFiles.removeValue(forKey: localId) ?? [])))
      }
    } else {
      keepClosed(Self.withFiles(draft, untaken))
    }
  }

  // keeps a closed composer's message as a draft, unless there's nothing.
  private func keepClosed(_ draft: Draft) {
    let draftId = drafts.get(draft.localId)?.draft.draftId ?? draft.draftId
    if draft.isEmpty && draftId == nil {
      // a save still queued goes with it; one that reached Gmail meanwhile is deleted there.
      drafts.replace(draft.localId) { Self.thrownAway($0, draft) }
    } else {
      drafts.save(draft)
      if draft.outboxId == nil { show(notice: .saved(localId: draft.localId)) }
    }
    refreshLocal()
    requestFlush()
  }

  /// what the device keeps of a draft thrown away, as Android's `thrownAway`: a delete waiting
  /// for Gmail when Gmail has a copy, so the next flush deletes it there; else nothing.
  static func thrownAway(_ current: StoredDraft?, _ draft: Draft) -> StoredDraft? {
    guard let draftId = current?.draft.draftId ?? draft.draftId else { return nil }
    var kept = current ?? StoredDraft(draft: draft, dirty: false, deleted: true, updatedAt: 0)
    kept.draft = draft
    kept.draft.draftId = draftId
    kept.draft.messageId = current?.draft.messageId ?? draft.messageId
    kept.deleted = true
    kept.pendingSend = nil
    return kept
  }

  /// close the composer, as it now stands (`request`), and throw its draft away later.
  ///
  /// the draft goes once the undo window ends, here and in Gmail; a scheduled send of it is
  /// canceled then. Until then ``undoDiscard(_:)`` brings it back.
  func discard(_ request: ComposeRequest) {
    let draft = request.draft
    takeDown(draft)
    // one discard waits at a time; an earlier one goes through now.
    for localId in discarding.keys { finishDiscard(localId) }
    let timer = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(Self.noticeMs))
      guard !Task.isCancelled else { return }
      self?.finishDiscard(draft.localId)
    }
    var kept = request
    kept.schedule = false
    discarding[draft.localId] = (kept, timer)
    publishLocal()
    show(notice: .discarded(localId: draft.localId))
  }

  /// take back a discard still in its undo window: the composer opens again as it was, its edits,
  /// typing and choices with it.
  func undoDiscard(_ localId: String) {
    show(notice: nil)
    guard let thrown = discarding.removeValue(forKey: localId) else { return }
    thrown.timer.cancel()
    publishLocal()
    show(thrown.request)
  }

  private func finishDiscard(_ localId: String) {
    guard let thrown = discarding.removeValue(forKey: localId) else { return }
    thrown.timer.cancel()
    let draft = thrown.request.draft
    // left deleted, so the next flush deletes it in Gmail when it has one and forgets it.
    let kept = withdrawHeld(localId, draft.outboxId) { Self.thrownAway($0, draft) }
    if kept == nil { drafts.remove(localId) }
    refreshLocal()
    requestFlush()
  }

  /// send the composer's message at `sendAt`, with `undoable`, else scheduled.
  ///
  /// `sendAt` is now plus the undo delay for Send. The draft goes to Gmail first; the outbox doc
  /// follows once Gmail has given it an id. With `done` (Send & done) a reply also marks its thread
  /// done, quietly: undoing the send puts the thread back.
  func send(
    _ request: ComposeRequest, draft: Draft, edited: Bool, unencrypted: Bool, sendAt: Int64,
    chosenAt: Int64?, undoable: Bool, done: Bool = false
  ) {
    sent += 1
    takeDown(draft)
    let doneEntry = done ? draft.threadId.flatMap { mail?.doneWithSend($0) } : nil
    let existing = draft.outboxId.flatMap { id in docs.first { $0.id == id } }
    let reuse = existing.map { [.waiting, .failed, .blocked].contains($0.status) } ?? false
    let outboxId = reuse ? existing?.id ?? Self.newOutboxId() : Self.newOutboxId()
    // a doc used again may fail again, and that is said again.
    failuresShown.remove(outboxId)
    retriesShown.remove(outboxId)
    var content = draft
    content.outboxId = outboxId
    show(
      notice: undoable
        ? .sending(outboxId: outboxId, localId: content.localId, until: sendAt)
        : .scheduled(
          outboxId: outboxId, localId: content.localId, sendAt: sendAt,
          markedDone: doneEntry != nil))
    sendDone[outboxId] = doneEntry.map { entry in (entry, undoable) }
    if undoable {
      sendingLocal.insert(content.localId)
    } else {
      sendingLocal.remove(content.localId)
    }
    // untouched since it opened from Gmail, its Gmail draft already holds it, unless a save is
    // still owed. Offline it waits on the device like any send, so the Outbox says so.
    let draftId = drafts.get(content.localId)?.draft.draftId ?? content.draftId
    let inGmail = !edited && !request.fromSavedCopy && draftId != nil && online
    saveSend(
      content,
      PendingSend(
        outboxId: outboxId, sendAt: sendAt, chosenAt: chosenAt, unencrypted: unencrypted,
        now: undoable), inGmail: inGmail)
    requestFlush()
  }

  // saves a send's draft on the device with its send waiting, for the next flush; one `inGmail`
  // isn't uploaded again.
  private func saveSend(_ draft: Draft, _ pending: PendingSend, inGmail: Bool = false) {
    let owed = drafts.get(draft.localId)?.dirty == true
    drafts.save(draft)
    drafts.update(draft.localId) { current in
      guard var current else { return nil }
      current.pendingSend = pending
      current.dirty = current.dirty && (owed || !inGmail)
      return current
    }
    refreshLocal()
  }

  /// send a message the app wrote itself (an unsubscribe request, an RSVP) right away.
  ///
  /// it goes through the same drafts and outbox as any send; no composer, no undo. Throws
  /// `InvalidAddressError` when an address can't be sent to, before anything is queued.
  func sendNow(_ draft: Draft) throws {
    let outboxId = Self.newOutboxId()
    var ready = draft
    ready.localId = newLocalId()
    ready.outboxId = outboxId
    let from = ready.from.flatMap { $0.email.isEmpty ? nil : $0 } ?? defaultSender
    ready.from = from
    if let bad = ([from] + ready.to + ready.cc + ready.bcc).first(where: {
      !PlainAddress.isPlainAddress($0.email.trimmingCharacters(in: .whitespacesAndNewlines))
    }) {
      throw InvalidAddressError(address: bad.email)
    }
    sendingLocal.insert(ready.localId)
    drafts.save(ready)
    drafts.update(ready.localId) { current in
      guard var current else { return nil }
      current.pendingSend = PendingSend(
        outboxId: outboxId, sendAt: Date().epochMs, chosenAt: nil, now: true)
      return current
    }
    refreshLocal()
    requestFlush()
  }

  /// take back a send: cancel its outbox doc (or the write still waiting), put back the thread it
  /// marked done, and reopen the draft.
  func undoSend(outboxId: String, localId: String) {
    sendingLocal.remove(localId)
    show(notice: nil)
    if let done = sendDone.removeValue(forKey: outboxId) {
      mail?.undoDoneWithSend(done.entry, reopen: true)
    }
    withdrawHeld(localId, outboxId, Self.unsent)
    refreshLocal()
    openLocal(localId)
    requestFlush()
  }

  /// open an outbox doc's draft: to edit while scheduled, blocked or failed (sending again
  /// reschedules), read-only while it goes out.
  func editScheduled(_ doc: OutboxDoc) {
    let main = docs.first { $0.id == OutboxCopies.baseOutboxId(doc.id) } ?? doc
    Task { await openDraft(main.draftId, outboxDoc: main) }
  }

  /// open a send from the Outbox: a reply that hasn't gone (`OutboxDrafts.outboxOpening`) opens
  /// its thread through `openThread`, where its line opens it in the composer; a new message, or
  /// one going out now, opens in the composer as ``editScheduled(_:)`` does.
  func openScheduled(_ doc: OutboxDoc, openThread: @escaping (String) -> Void) {
    let main = docs.first { $0.id == OutboxCopies.baseOutboxId(doc.id) } ?? doc
    let threadId = main.threadId.flatMap { $0.isEmpty ? nil : $0 }
    Task {
      var count = 0
      if let threadId { count = await sentOrReceived(threadId) }
      if let threadId,
        OutboxDrafts.outboxOpening(main.status.rawValue, sentOrReceived: count) == .thread
      {
        openThread(threadId)
      } else {
        await openDraft(main.draftId, outboxDoc: main)
      }
    }
  }

  // how many messages of Gmail thread `threadId` were sent or received; 0 when it can't be read.
  private func sentOrReceived(_ threadId: String) async -> Int {
    let messages =
      (try? await backend.messageHeaders(threadId: threadId, priority: .visible)) ?? []
    return messages.filter { !($0.labelIds ?? []).contains(SystemLabel.draft) }.count
  }

  /// cancel a send that hasn't gone (scheduled, retrying, blocked or failed); the draft stays in
  /// Drafts.
  func cancelScheduled(_ doc: OutboxDoc) {
    let sendId = OutboxCopies.baseOutboxId(doc.id)
    // the rules refuse deleting a doc mid-attempt.
    if docs.contains(where: { OutboxCopies.baseOutboxId($0.id) == sendId && $0.status == .sending })
    {
      showNotice("It's being sent right now, so it can't be canceled.")
      return
    }
    if composer?.draft.outboxId == sendId {
      composer?.draft.outboxId = nil
      composer?.scheduledAt = nil
    }
    if let localId = localByOutbox[sendId]?.localId {
      withdrawHeld(localId, sendId, Self.unsent)
    } else {
      withdraw(sendId, restore: true)
    }
    refreshLocal()
    showNotice(
      Outbox.mayHaveGone(doc)
        ? "Canceled. It may already have gone, so check Sent."
        : "Canceled. The message is in Drafts.")
  }

  /// take a send held on this device out of the outbox before it has a doc: the message stays a
  /// draft.
  func cancelHeld(_ localId: String) {
    sendingLocal.remove(localId)
    guard let pending = drafts.get(localId)?.pendingSend else { return }
    withdrawHeld(localId, pending.outboxId, Self.unsent)
    refreshLocal()
    requestFlush()
    showNotice(
      pending.now
        ? "Canceled. The message is in Drafts." : "Schedule canceled. The message is in Drafts.")
  }

  /// send a failed or blocked message again, after the undo delay.
  func sendAgain(_ doc: OutboxDoc) {
    let sendAt = Date().epochMs + SendSuggest.undoSendDelayMs
    failuresShown.remove(doc.id)
    retriesShown.remove(doc.id)
    backend.writeOutbox(
      id: doc.id, draftId: doc.draftId, from: doc.from, sendAt: sendAt, chosenAt: nil,
      threadId: doc.threadId)
    if let localId = localByOutbox[doc.id]?.localId {
      show(notice: .sending(outboxId: doc.id, localId: localId, until: sendAt))
    } else {
      showNotice("Sending again")
    }
  }

  /// open a kept draft in the composer again, from this device or else from Gmail.
  func reopenDraft(_ localId: String) {
    show(notice: nil)
    let draftId = drafts.get(localId)?.draft.draftId
    if !openLocal(localId), let draftId { Task { await openDraft(draftId) } }
  }

  private func requestFlush() {
    guard !closed else { return }
    Task {
      if await !flush() { onPending?() }
    }
  }

  /// send drafts saved on the device to Gmail and write the outbox docs waiting on them.
  ///
  /// stops at the first one the network or Gmail can't take yet. Returns whether nothing is left.
  func flush() async -> Bool {
    guard !closed else { return false }
    if let flushRun {
      flushAgain = true
      return await flushRun.value
    }
    let run = Task { await flushAll() }
    flushRun = run
    return await run.value
  }

  // cleared as the run ends, before any awaiter wakes, so a flush asked for after starts anew.
  private func flushAll() async -> Bool {
    defer { flushRun = nil }
    await drafts.ready()
    guard readyToFlush() else {
      flushOnRead = true
      return false
    }
    repeat {
      flushAgain = false
      if closed { return false }
      if let stopped = await flushOnce() {
        refreshLocal()
        return stopped
      }
    } while flushAgain
    refreshLocal()
    return true
  }

  // whether to encrypt, and an encrypted send's Bcc copies, come from the account, the outbox and
  // whether encryption is available to the account: nothing goes until all three are known, as
  // unknown would build it plain.
  private func readyToFlush() -> Bool {
    if let account = mail?.account {
      account.profileLoaded && account.outboxLoaded && encryption.available != nil
    } else {
      false
    }
  }

  // one pass over the drafts on the device; false when the network or Gmail can't take one yet,
  // else nil.
  private func flushOnce() async -> Bool? {
    for draft in drafts.all {
      // signed out meanwhile: the rest waits for the account's next session.
      if closed || Task.isCancelled { return false }
      let localId = draft.localId
      do {
        if draft.deleted {
          if let id = draft.draft.draftId {
            do {
              try await backend.deleteDraft(id: id)
            } catch let error as GoogleAPIError where error.isNotFound {}
          }
          drafts.remove(localId)
          continue
        }
        // its send is under way: the draft must stay as it is until that settles.
        if isLocked(draft.draft.outboxId) { continue }
        if let pending = draft.pendingSend {
          try await writeSend(draft, pending, rewrite: false)
        } else if let scheduled = waitingDoc(draft.draft.outboxId) {
          // an edited scheduled send: its messages are built and saved again, its time kept.
          if draft.dirty {
            try await writeSend(
              draft,
              PendingSend(
                outboxId: scheduled.id, sendAt: scheduled.sendAt, chosenAt: scheduled.chosenAt),
              rewrite: true)
          }
        } else if draft.dirty {
          try await upload(draft)
        }
      } catch {
        if closed { return false }
        let problem = Compose.buildProblem(error)
        if problem == nil && GmailErrors.retryLater(error) { return false }
        // gmail refused it for good, or an address or header can't be sent: keep it here,
        // unsent, and say so. A send whose doc was never written lets go of its id, else the
        // draft would look sent elsewhere and be dropped.
        let docIds = Set(docs.map(\.id))
        drafts.update(localId) { current in
          guard var current else { return nil }
          current.dirty = false
          current.pendingSend = nil
          if let outboxId = current.draft.outboxId, !docIds.contains(outboxId) {
            current.draft.outboxId = nil
          }
          return current
        }
        sendingLocal.remove(localId)
        let text: String =
          if let problem {
            draft.pendingSend != nil
              ? "Not sent. \(problem)" : "Couldn't save the draft to Gmail. \(problem)"
          } else {
            "Gmail didn't take the draft: \(ChangeQueue.said(error))"
          }
        show(notice: .failed(text + putBackDone(draft.pendingSend?.outboxId)))
        // put away on Send; brought back to fix.
        if problem != nil && draft.pendingSend != nil && composer == nil { openLocal(localId) }
      }
    }
    return nil
  }

  private func waitForUnlock() {
    showNotice("Unlock encrypted mail to save or send this message.")
  }

  // keeps a doc as it is unless something in it changes, so an edit doesn't touch what it
  // needn't.
  private func writeDoc(
    _ docId: String, draftId: String, from: String, _ pending: PendingSend, threadId: String?
  ) {
    let existing = docs.first { $0.id == docId }
    let same =
      existing?.status == .waiting && existing?.draftId == draftId && existing?.from == from
      && existing?.sendAt == pending.sendAt && existing?.chosenAt == pending.chosenAt
      && existing?.threadId == threadId
    if !same {
      backend.writeOutbox(
        id: docId, draftId: draftId, from: from, sendAt: pending.sendAt,
        chosenAt: pending.chosenAt, threadId: threadId)
    }
  }

  private func dropCopies(_ copies: [OutboxDoc]) {
    for doc in copies { backend.deleteOutbox(id: doc.id) }
    deleteDrafts(copies.map(\.draftId))
  }

  private func deleteDrafts(_ draftIds: [String]) {
    guard !draftIds.isEmpty else { return }
    let backend = backend
    Task {
      for id in draftIds { try? await backend.deleteDraft(id: id) }
    }
  }

  /// whether a send built from a draft may still write its outbox docs, given the draft as it is
  /// now, as Android's `sendStands`: not undone, discarded or sent again meanwhile.
  static func sendStands(
    _ current: StoredDraft?, _ pending: PendingSend, rewrite: Bool, waiting: Bool
  ) -> Bool {
    guard let current, !current.deleted else { return false }
    if rewrite {
      return current.pendingSend == nil && current.draft.outboxId == pending.outboxId && waiting
    } else {
      return current.pendingSend == pending
    }
  }

  // writes a send's outbox docs (`docs`: doc id to draft id), from `from`, if the draft, read
  // again now, still asks for this send; then drops the copies it replaced. Otherwise the drafts
  // made for it (`created`) are deleted. Returns whether the docs were written.
  @discardableResult
  private func commitSend(
    _ draft: StoredDraft, _ pending: PendingSend, rewrite: Bool, from: String,
    docs written: [(String, String)], replaced: [OutboxDoc], created: [String],
    draftThreadId: String?
  ) -> Bool {
    let content = draft.draft
    let localId = draft.localId
    // signed out meanwhile: the drafts stay as they are for the account's next session.
    if closed { return false }
    guard
      Self.sendStands(
        drafts.get(localId), pending, rewrite: rewrite, waiting: waitingDoc(pending.outboxId) != nil
      )
    else {
      deleteDrafts(created)
      return false
    }
    unheardDocs.insert(pending.outboxId)
    for (docId, draftId) in written {
      let threadId =
        docId == pending.outboxId ? content.threadId ?? draftThreadId : content.threadId
      writeDoc(docId, draftId: draftId, from: from, pending, threadId: threadId)
      if OutboxCopies.isCopyId(docId) {
        copiesWritten[pending.outboxId, default: [:]][docId] = draftId
      }
    }
    if !rewrite {
      drafts.update(localId) { current in
        guard var current else { return nil }
        current.pendingSend = nil
        current.draft.outboxId = pending.outboxId
        return current
      }
    }
    dropCopies(replaced)
    // the save gave the draft a new message id. Its row and thread find the old copy they still
    // hold through the draft's earlier ids; reading them again brings Gmail's copy.
    if !pending.now { scheduledSaved?() }
    if pending.now && written.count == 1, let main = written.first {
      sendWhenDue(pending.outboxId, draftId: main.1, from: from, sendAt: pending.sendAt)
    }
    refreshLocal()
    return true
  }

  // when a send now's undo window ends, send it from this device if it is still here, online and
  // from a Gmail address, skipping the server task's cold start; the server stays the backup.
  private func sendWhenDue(_ outboxId: String, draftId: String, from: String, sendAt: Int64) {
    directSends[outboxId] = sendAt
    dueSends[outboxId]?.cancel()
    dueSends[outboxId] = Task {
      try? await Task.sleep(for: .milliseconds(max(0, sendAt - Date().epochMs)))
      guard !Task.isCancelled, !closed else { return }
      // the doc's fields are checked on the doc as stored, in the claim.
      let seen = docs.first { $0.id == outboxId }.map {
        DirectSendDoc(status: $0.status.rawValue, sendAt: $0.sendAt, fields: [])
      }
      if mayClaim(outboxId, from: from, sendAt: sendAt)(seen) {
        let deps = DirectSender(
          backend: backend, outboxId: outboxId, draftId: draftId,
          mayClaim: { self.mayClaim(outboxId, from: from, sendAt: sendAt) })
        _ = await DirectSend.sendDirectly(deps, draftId: draftId, from: from)
      }
      if directSends[outboxId] == sendAt {
        directSends[outboxId] = nil
        dueSends[outboxId] = nil
      }
    }
  }

  // whether this device may claim send `outboxId` given the doc as stored, from the app's state
  // as it is when asked: the claim asks again after reading the draft.
  private func mayClaim(_ outboxId: String, from: String, sendAt: Int64)
    -> @Sendable (
      DirectSendDoc?
    ) -> Bool
  {
    let sendAs = sendAsList.map {
      SendAsAddress(
        sendAsEmail: $0.sendAsEmail, isPrimary: $0.isPrimary,
        verificationStatus: $0.verificationStatus)
    }
    // only while on screen: an app in the background may be stopped between the claim and the
    // handover.
    let sendNow = !closed && directSends[outboxId] == sendAt && onScreen()
    let count = max(1, sendDocs(outboxId).count)
    let online = online
    let gmailRoute = DirectSend.isGmailRoute(
      from, sendAs: sendAs, resendDomain: Pgp.encryptingDomain)
    return { doc in
      DirectSend.directSendDecision(
        DirectSendInput(
          sendNow: sendNow, docs: count, online: online, gmailRoute: gmailRoute,
          wroteSendAt: sendAt, doc: doc, now: Date().epochMs)) == .send
    }
  }

  // whether the send is still asked for: to stop early.
  private func stillStands(_ draft: StoredDraft, _ pending: PendingSend, rewrite: Bool) -> Bool {
    !closed
      && Self.sendStands(
        drafts.get(draft.localId), pending, rewrite: rewrite,
        waiting: waitingDoc(pending.outboxId) != nil)
  }

  // each copy's recipient, from its draft's outer Bcc header; a copy whose draft is gone has none.
  private func copyOwners(_ copies: [OutboxDoc]) async throws -> [String: OutboxDoc] {
    var owners: [String: OutboxDoc] = [:]
    for doc in copies {
      let headers: [HeaderLine]
      do {
        headers = try await backend.draftHeaders(id: doc.draftId).headers
      } catch let error as GoogleAPIError where error.isNotFound {
        continue
      }
      let bcc = headers.first { $0.name.lowercased() == "bcc" }?.value
      if let owner = PeopleFormat.parseAddressList(bcc).first {
        owners[PlainAddress.addressKey(owner.email)] = doc
      }
    }
    return owners
  }

  // the draft now holds `saved`; when `clean` it stays dirty only if typed again since `draft`
  // was read. Discarded meanwhile, the saved draft is deleted when nothing is left of it here.
  private func markUploaded(_ draft: StoredDraft, _ saved: GmailDraftRef, clean: Bool = true) {
    if let former = drafts.get(draft.localId)?.draft.messageId, former != saved.messageId,
      !saved.messageId.isEmpty, formerMessageIds[draft.localId]?.contains(former) != true
    {
      formerMessageIds[draft.localId, default: []].append(former)
    }
    let kept = drafts.update(draft.localId) { current in
      guard var current else { return nil }
      current.draft.draftId = saved.draftId
      // each save gives the draft a new message id; its thread finds Gmail's copy by it.
      if !saved.messageId.isEmpty { current.draft.messageId = saved.messageId }
      if !saved.threadId.isEmpty { current.draft.draftThreadId = saved.threadId }
      if !current.deleted {
        current.dirty = current.dirty && (!clean || current.updatedAt != draft.updatedAt)
      }
      return current
    }
    if kept == nil {
      deleteDrafts([saved.draftId])
    } else if kept?.deleted == false, composer?.draft.localId == draft.localId {
      liveDraft?.draftId = saved.draftId
    }
    refreshLocal()
  }

  // puts back the thread a failed Send & done of `outboxId` marked done, unless it was scheduled;
  // returns what the failure's message adds then.
  private func putBackDone(_ outboxId: String?) -> String {
    guard let outboxId, let done = sendDone.removeValue(forKey: outboxId) else { return "" }
    guard done.undoable else { return "" }
    mail?.undoDoneWithSend(done.entry, reopen: false)
    return " \(Self.threadBack)"
  }

  // a send whose messages can't be built without the key, or without knowing who has one, fails
  // rather than going in the clear, saying `text`.
  private func failLocked(
    _ draft: StoredDraft, _ pending: PendingSend,
    text: String = "Not sent: encrypted mail is locked on this device."
  ) {
    let keepDoc = docs.contains { $0.id == pending.outboxId }
    drafts.update(draft.localId) { current in
      guard var current else { return nil }
      current.pendingSend = nil
      current.dirty = true
      current.draft.outboxId = keepDoc ? pending.outboxId : nil
      return current
    }
    sendingLocal.remove(draft.localId)
    refreshLocal()
    show(
      notice: .failed(text + putBackDone(pending.outboxId)))
  }

  // builds a send's messages, saves their drafts, then writes their outbox docs. An encrypted send
  // with Bcc becomes several messages (docs/compose-contract.md, "Encrypted sends with Bcc"): the
  // first replaces the composer's draft, each Bcc copy has its own draft and doc. On `rewrite` (an
  // edited scheduled send) a copy whose recipient is still in Bcc is updated in place and its doc
  // kept; removed recipients' copies go. On a locked device a send fails and an edit waits.
  private func writeSend(_ draft: StoredDraft, _ pending: PendingSend, rewrite: Bool) async throws {
    // one From for the messages and their docs, which the server checks against each other.
    let from = draft.draft.from ?? defaultSender
    var content = draft.draft
    content.from = from
    let messages: [OutgoingMessage]
    do {
      messages = try await encryption.outgoing(
        content, defaultFrom: from, sending: true, unencrypted: pending.unencrypted)
    } catch is MailLockedError {
      if rewrite { waitForUnlock() } else { failLocked(draft, pending) }
      return
    } catch is UnknownKeysError {
      // an edited scheduled send keeps its time and tries again at the next flush.
      if rewrite {
        showNotice(UnknownKeysError.text)
      } else {
        failLocked(draft, pending, text: UnknownKeysError.text)
      }
      return
    }
    let oldCopies = sendDocs(pending.outboxId).filter { OutboxCopies.isCopyId($0.id) }
    guard messages.count > 1, let first = messages.first else {
      let message = messages.first ?? OutgoingMessage(mime: "")
      // a draft Gmail holds as it stands goes as is; an encrypted one, or one that says why it
      // isn't, is built again, as an earlier save may predate a key or the choice.
      var draftId =
        !draft.dirty && !message.encrypted && message.plainReason == nil ? content.draftId : nil
      var threadId = content.draftThreadId
      if draftId == nil {
        let saved = try await backend.saveDraft(
          content, draftId: content.draftId, mime: message.mime)
        markUploaded(draft, saved)
        draftId = saved.draftId
        if !saved.threadId.isEmpty { threadId = saved.threadId }
      }
      guard let draftId else { return }
      commitSend(
        draft, pending, rewrite: rewrite, from: from.email, docs: [(pending.outboxId, draftId)],
        replaced: oldCopies, created: [], draftThreadId: threadId)
      return
    }
    let owners = rewrite || !oldCopies.isEmpty ? try await copyOwners(oldCopies) : [:]
    var nextNumber =
      OutboxCopies.nextCopyNumbers(oldCopies.map(\.id), baseId: pending.outboxId, count: 1).first
      ?? 1
    var kept: Set<String> = []
    var saved: [(String, String)] = []
    var created: [String] = []
    let main = try await backend.saveDraft(content, draftId: content.draftId, mime: first.mime)
    // its id is kept at once so a retry updates it, but it stays dirty until every copy is saved.
    markUploaded(draft, main, clean: false)
    saved.append((pending.outboxId, main.draftId))
    for message in messages.dropFirst() {
      guard stillStands(draft, pending, rewrite: rewrite) else {
        deleteDrafts(created)
        return
      }
      let owner = message.bccCopy.flatMap { owners[PlainAddress.addressKey($0.email)] }
        .flatMap { kept.contains($0.id) ? nil : $0 }
      let docId: String
      if let owner {
        docId = owner.id
      } else {
        docId = OutboxCopies.copyOutboxId(pending.outboxId, copy: nextNumber)
        nextNumber += 1
      }
      kept.insert(docId)
      // a new message's copies thread on their own; a reply's stay in its thread.
      let copyDraftId: String
      do {
        copyDraftId = try await backend.saveDraft(
          content, draftId: owner?.draftId, mime: message.mime
        ).draftId
      } catch {
        // the retry makes its copies again, so those made here would be left over in Gmail.
        deleteDrafts(created)
        throw error
      }
      if copyDraftId != owner?.draftId { created.append(copyDraftId) }
      saved.append((docId, copyDraftId))
    }
    let written = commitSend(
      draft, pending, rewrite: rewrite, from: from.email, docs: saved,
      replaced: oldCopies.filter { !kept.contains($0.id) }, created: created,
      draftThreadId: main.threadId.isEmpty ? content.draftThreadId : main.threadId)
    // not sent after all: the main draft holds the To and Cc message, so it is saved whole again.
    markUploaded(draft, main, clean: written)
  }

  // an autosaved draft; on a locked device that must encrypt it waits for an unlock.
  private func upload(_ draft: StoredDraft) async throws {
    let messages: [OutgoingMessage]
    do {
      messages = try await encryption.outgoing(
        draft.draft, defaultFrom: defaultSender, sending: false, unencrypted: false)
    } catch is MailLockedError {
      waitForUnlock()
      return
    }
    let saved = try await backend.saveDraft(
      draft.draft, draftId: draft.draft.draftId, mime: messages.first?.mime ?? "")
    markUploaded(draft, saved)
  }

  /// stop for good, as the session ends (sign-out), as Android's `close`: what the open composer
  /// holds and hasn't saved yet is kept on the device first, then the flush, the sends waiting for
  /// their undo window, the discards waiting for theirs and the bar's timer stop, so nothing
  /// more reaches the account's backend, and the drafts stop being written.
  func close() {
    guard !closed else { return }
    if let live = liveDraft, composer?.draft.localId == live.localId, liveEdited,
      !isLocked(live.outboxId), !untouchedSchedule(live, edited: liveEdited),
      !(live.isEmpty && (drafts.get(live.localId)?.draft.draftId ?? live.draftId) == nil)
    {
      drafts.save(live)
    }
    closed = true
    flushRun?.cancel()
    for task in dueSends.values { task.cancel() }
    dueSends = [:]
    // a discard not through yet leaves its draft as it was.
    for thrown in discarding.values { thrown.timer.cancel() }
    discarding = [:]
    noticeTimer?.cancel()
    drafts.close()
  }

  /// how many drafts haven't reached Gmail, for the sign-out question.
  var unsynced: Int { drafts.unsynced }
}

// what a send now from this device talks to: the backend, for one outbox doc.
@MainActor
private struct DirectSender: DirectSendDeps {
  let backend: any MailBackend
  let outboxId: String
  let draftId: String
  // the claim's check, made from the app's state when the claim starts.
  let mayClaim: @MainActor () -> @Sendable (DirectSendDoc?) -> Bool

  func readDraft(_ draftId: String) async throws -> (messageId: String, headers: [HeaderLine]) {
    try await backend.draftHeaders(id: draftId)
  }

  func claim(_ claim: DeviceClaim) async throws -> Bool {
    try await backend.claimDirect(
      id: outboxId, draftId: draftId, claim: claim, mayClaim: mayClaim())
  }

  func sendDraft(_ draftId: String) async throws -> SentMessage {
    try await backend.sendDraft(id: draftId)
  }

  func recordSent(_ sent: SentMessage, deviceClaim: String) {
    backend.recordDirectSent(id: outboxId, sent: sent, deviceClaim: deviceClaim)
  }

  func recordRefused(_ message: String, deviceClaim: String) {
    backend.recordDirectRefused(id: outboxId, message: message, deviceClaim: deviceClaim)
  }

  func newClaimId() -> String {
    UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
  }

  func now() -> Int64 { Date().epochMs }
}

// a shared file read for a draft, or why it can't be attached.
private enum SharedRead: Sendable {
  case read(DraftAttachment)
  case overLimit
  case unreadable

  init(_ file: SharedFile) {
    let size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    if ComposeMime.encodedSize(Int64(size)) > ComposeMime.maxMessageBytes {
      self = .overLimit
    } else if let data = try? Data(contentsOf: file.url) {
      self = .read(DraftAttachment(filename: file.name, mimeType: file.mimeType, data: data))
    } else {
      self = .unreadable
    }
  }
}
