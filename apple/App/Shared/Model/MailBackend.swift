import Foundation
import InboxCore

/// which learned counts a pick feeds: the snooze menu's or the schedule sheet's.
enum StatsKind: Hashable, Sendable {
  /// `users/{uid}/meta/snoozeStats`.
  case snooze
  /// `users/{uid}/meta/sendStats`.
  case send

  /// the doc's name under `users/{uid}/meta`.
  var docName: String {
    switch self {
    case .snooze: "snoozeStats"
    case .send: "sendStats"
    }
  }
}

/// a change to the learned counts: what to add, the counts after, and the last custom pick when
/// it changed.
struct StatsChange: Sendable {
  /// what to add to the stored counts.
  var deltas: SnoozeVoteDeltas
  /// the counts once added, as the app now holds them.
  var next: SnoozeDevicePartition
  /// whether `lastCustom` is written.
  var writesLastCustom: Bool
  /// the last custom pick to write; nil clears it.
  var lastCustom: SnoozeLastCustom?
}

/// one page of Gmail's history, as the check for newer mail on snoozed threads reads it.
struct HistoryPage: Sendable {
  /// the page's records.
  var records: [ScannedRecord]
  /// token for the next page; nil on the last.
  var nextPageToken: String?
}

/// everything the screens read and change, behind one protocol: Gmail and Firestore for a signed-in
/// account (`GoogleBackend`), or made-up mail kept in memory (`DemoBackend`, debug builds only).
@MainActor
protocol MailBackend: AnyObject {
  /// the account's address.
  var email: String { get }

  /// the account's id (the Firebase uid), which passkeys name as their user.
  var accountId: String { get }

  /// what opens encrypted mail in threads and drafts; set by the mail model, held weakly.
  var decrypter: (any MailDecrypting)? { get set }

  /// where this device keeps the unlocked private key.
  var keyVault: any KeyVault { get }

  /// where this device caches recipients' keys.
  var keyCache: any KeyCacheStore { get }

  /// where this device keeps decrypted mail.
  var decryptedStore: DecryptedStore { get }

  /// look up an address's OpenPGP key (WKD, then keys.openpgp.org).
  func lookupKey(_ address: String) async -> KeyAnswer

  /// whether the account's ID token carries the custom claim `admin: true`, now and each time the
  /// token changes; for now it decides whether encryption shows at all (``Encryption/available``).
  func adminUpdates() -> AsyncStream<Bool>

  /// a message's whole RFC 822 text, for decrypting it.
  func rawMessage(id: String) async throws -> [UInt8]

  /// write `users/{uid}.pgp` whole, or remove it (nil).
  func writePgp(_ record: PgpRecord?) async throws

  /// the account's labels, with the app's settings for each.
  func labels() async throws -> [MailLabel]

  /// how many threads carry Gmail's DRAFT label, as Gmail counts them.
  func draftThreadCount() async throws -> Int

  /// one page of a list's threads; Snoozed, Todos and Outbox come from `accountState` instead.
  func threads(in view: MailView, pageToken: String?) async throws -> ThreadPage

  /// one page of the inbox's own threads, less those `query` leaves out (`Bundles.inboxExclusion`;
  /// empty for none).
  func inboxThreads(query: String, pageToken: String?) async throws -> ThreadPage

  /// a list's first page as last loaded on this device, shown before Gmail answers; nil when the
  /// device holds none.
  func savedThreads(in view: MailView) async -> ThreadPage?

  /// a bundle's threads as last loaded on this device, and its next page's token; nil when the
  /// device holds none.
  func savedBundleThreads(labelId: String) async -> ThreadPage?

  /// when Gmail's usage-limit pause ends, epoch milliseconds; in the past when none runs.
  func gmailPausedUntil() async -> Int64

  /// one page of the inbox's threads of one bundle label, newest first, read at `priority`: the
  /// first `Bundles.firstPage`, then `Bundles.pageSize` a page.
  func bundleThreads(labelId: String, pageToken: String?, priority: CallPriority) async throws
    -> ThreadPage

  /// up to `limit` threads carrying every one of `labelIds`, as Gmail lists them, none read.
  func threadStubs(labelIds: [String], limit: Int) async throws -> [GmailThreadStub]

  /// threads by id, for those a list needs but didn't list (snoozed threads, todos' emails), read
  /// at `priority`.
  func summaries(ids: [String], priority: CallPriority) async throws -> [ThreadSummary]

  /// an open thread with every message.
  func thread(id: String) async throws -> MailThread

  /// a thread's saved copy on this device, for drawing beside the open one: no fetch, and not
  /// counted as opened; nil when it isn't saved.
  func savedThread(id: String) async -> MailThread?

  /// a thread's messages with headers only, read at `priority`, for decrypting its encrypted ones
  /// in the background.
  func messageHeaders(threadId: String, priority: CallPriority) async throws -> [GmailMessage]

  /// who an answer to message `messageId` of thread `threadId` weighs, from the saved copy when
  /// it holds the thread, else from Gmail's headers.
  func messageRecipients(threadId: String, messageId: String) async throws -> ReplyParticipants

  /// one page of the messages a Gmail search finds, newest first, and the next page's token.
  func messagePage(query: String, pageToken: String?, priority: CallPriority) async throws
    -> GmailMessageList

  /// the ids of up to `limit` threads a Gmail search finds, and whether it finds more.
  func threadIds(matching query: String, limit: Int) async throws -> (ids: [String], more: Bool)

  /// make a Gmail filter; returns Gmail's id for it.
  func createFilter(_ filter: GmailFilter) async throws -> String?

  /// every Gmail filter of the account.
  func filters() async throws -> [GmailFilter]

  /// delete a Gmail filter; one already gone counts as deleted.
  func deleteFilter(id: String) async throws

  /// make a user label; returns Gmail's id, that of a label Gmail already has by the name when
  /// it refuses a duplicate (a try that timed out but was made, or one made elsewhere).
  func createLabel(name: String, color: LabelColorInput?) async throws -> String

  /// rename a label or change its colors; nil leaves that part as it is.
  func updateLabel(id: String, name: String?, color: LabelColorInput?) async throws

  /// merge `patch` into a label's stored settings (`labelPrefs`).
  func saveLabelPrefs(labelId: String, patch: [String: JSONValue]) async throws

  /// forget a label's stored settings.
  func deleteLabelPrefs(labelId: String) async throws

  /// the addresses mail may be forwarded to; none when they can't be read.
  func forwardingAddresses() async -> [String]

  /// an attachment's data, base64url as Gmail gives it.
  func attachment(messageId: String, attachmentId: String) async throws -> String

  /// the user's Google Calendar event with this iCalendar UID, or its one occurrence starting at
  /// `occurrenceStart` (epoch ms); nil when the calendar has none.
  func calendarEvent(iCalUID: String, occurrenceStart: Int64?) async throws
    -> GoogleCalendarEvent?

  /// the user's busy events overlapping `start` to `end` (epoch ms), other than the invite's own.
  func overlapping(start: Int64, end: Int64, exceptICalUID: String?) async throws
    -> [GoogleCalendarEvent]

  /// answer an event in the user's Google Calendar (`accepted`, `tentative` or `declined`).
  func respond(to event: GoogleCalendarEvent, status: String) async throws -> GoogleCalendarEvent

  /// ask a list's one-click unsubscribe URL to unsubscribe, through the `unsubscribe` callable.
  func unsubscribeOneClick(messageId: String, url: String, post: String) async -> OneClickResult

  /// always show images from a sender (merge-writes `settings.imageSenders.<address>`), or stop
  /// (deletes that field).
  func setImageSender(_ address: String, always: Bool) async throws

  /// add and remove labels on every message of a thread.
  func modify(threadId: String, add: [String], remove: [String]) async throws

  /// snooze a thread until a local wall time, or wake it (nil).
  func setSnooze(threadId: String, until: String?, watermark: String?) async throws

  /// write a todo of its own (new, changed or a tombstone), every field.
  func saveTodo(_ todo: Todo) async throws

  /// write a todo on an email (new, changed or a tombstone).
  func saveEmailTodo(_ todo: EmailTodo) async throws

  /// the todo of its own `id`, tombstone or not, read from Firestore (the device's copy when
  /// offline); nil when there is no such doc or it is an email's todo.
  func todo(id: String) async throws -> Todo?

  /// every todo not deleted, read from the server, not the device's copy; throws offline.
  func serverTodos() async throws -> (todos: [Todo], emailTodos: [EmailTodo])

  /// one page of Gmail's history from `startHistoryId`.
  func history(startHistoryId: String, pageToken: String?) async throws -> HistoryPage

  /// add a pick to the learned counts.
  func saveStats(_ kind: StatsKind, _ change: StatsChange) async throws

  /// record tag uses (`meta/tagUses`): set `change.set` to `time`, remove `change.drop`.
  func saveTagUses(_ change: TagRecordChange, at time: Int64) async throws

  /// save a draft as `mime` (what the composer built, encrypted or not): a new Gmail draft when
  /// `draftId` is nil or Gmail no longer has it, else that one replaced, in `threadId` for a
  /// reply. Returns the draft, its new message and its thread.
  func saveDraft(_ draft: Draft, draftId: String?, mime: String) async throws -> GmailDraftRef

  /// delete a draft.
  func deleteDraft(id: String) async throws

  /// a Gmail draft read for the composer (decrypted, its files fetched).
  func draft(id: String) async throws -> Draft

  /// one page of Gmail's drafts, newest first, and the next page's token.
  func draftPage(pageToken: String?) async throws -> (refs: [GmailDraftRef], next: String?)

  /// a draft's message id and headers (`drafts.get`, metadata).
  func draftHeaders(id: String) async throws -> (messageId: String, headers: [HeaderLine])

  /// set a draft's outer `Bcc` to `bcc` without decrypting it (`OutboxCopies.withBccHeader`),
  /// keeping the rest of its message as it is.
  func setDraftBcc(id: String, bcc: [Person]) async throws

  /// send a Gmail draft now (`drafts.send`).
  func sendDraft(id: String) async throws -> SentMessage

  /// gmail's send-as addresses; none when they can't be read.
  func sendAs() async -> [GmailSendAs]

  /// claim `name`@hafa.cc for the account (`claimAddress`, docs/address-contract.md).
  func claimAddress(name: String) async throws

  /// the address this account held before it was deleted, the only one it can take back; nil
  /// for none (`formerAddress`).
  func formerAddress() async throws -> String?

  /// ask the server to look for the address's confirmation again (`checkAddress`).
  func checkAddress() async throws

  /// why an address call failed, as the user reads it.
  func addressErrorText(_ error: Error) -> String

  /// write an outbox doc whole as `waiting`: a new send, a reschedule or a retry. Firestore keeps
  /// it while offline.
  func writeOutbox(
    id: String, draftId: String, from: String, sendAt: Int64, chosenAt: Int64?, threadId: String?)

  /// delete an outbox doc: undo, cancel, or done with a result.
  func deleteOutbox(id: String)

  /// claim a send now for this device in a transaction (shared/src/direct-send.ts): only when the
  /// doc as stored still names `draftId` and `mayClaim` says so for it, moving it to `sending`
  /// with `claim`. False when it isn't this device's to send; throws when the transaction fails.
  func claimDirect(
    id: String, draftId: String, claim: DeviceClaim,
    mayClaim: @escaping @Sendable (DirectSendDoc?) -> Bool
  ) async throws -> Bool

  /// record this device's send now, claimed under `deviceClaim`, as sent.
  func recordDirectSent(id: String, sent: SentMessage, deviceClaim: String)

  /// record this device's send now, claimed under `deviceClaim`, as refused by Gmail for good.
  func recordDirectRefused(id: String, message: String, deviceClaim: String)

  /// where this account's drafts are kept on the device.
  var draftStore: DraftStore { get }

  /// the contacts kept on the device from the last read, for suggestions offline.
  func savedContacts() async -> [Contact]

  /// the saved and other contacts, read whole from the People API.
  func allContacts() async throws -> [Contact]

  /// save the synced settings.
  func saveSettings(_ settings: AccountSettings) async throws

  /// the account's Firestore state, current and as it changes.
  func accountUpdates() -> AsyncStream<AccountState>

  /// what the mail saved on this device for reading offline holds, for Settings.
  var savedMail: SavedMailInfo { get }

  /// runs when the saved copy changes, with `true` when lists built from it may now show more;
  /// set by the mail model.
  var onSavedMailChange: (@MainActor (_ listsChanged: Bool) -> Void)? { get set }

  /// runs with each Gmail call's outcome (InboxCore's `ConnectionEvent`); set by the mail model.
  var onConnection: (@MainActor (ConnectionEvent) -> Void)? { get set }

  /// whether an error means the server couldn't be reached, as opposed to it refusing.
  func isOffline(_ error: Error) -> Bool

  /// bring the saved copy up to date from Gmail's history; a rebuild it needs (the first fill,
  /// more days, or a history id Gmail no longer knows) goes on in the background.
  func syncSavedMail() async

  /// wait for the saved copy's running sync and rebuild; whether it is filled and came back whole.
  func savedMailSettled() async -> Bool

  /// save `days` days of mail besides the inbox: more fetch the older mail, fewer drop it.
  func setSavedMailDays(_ days: Int) async

  /// how many bytes the saved copy takes on this device.
  func savedMailBytes() async -> Int64

  /// every thread this device holds a row for, with its saved text, for searching offline.
  func savedSearchThreads() async -> [SavedSearchThread]

  /// where this account's changes waiting for Gmail are kept.
  var queueStore: QueueStore { get }

  /// sign out of the account, clearing this device; `forced` (Gmail access was lost) keeps the
  /// changes still waiting for Gmail for the account's next sign-in.
  func signOut(forced: Bool) async

  /// delete the account on the server; ``clearDeletedAccount()`` then clears this device, once
  /// the session has ended.
  func deleteAccount() async throws

  /// sign out of the account just deleted and clear this device, its unsent work too.
  func clearDeletedAccount() async
}
