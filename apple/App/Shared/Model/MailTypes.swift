import Foundation
import InboxCore

/// gmail's system label ids the app reads.
enum SystemLabel {
  static let inbox = "INBOX"
  static let starred = "STARRED"
  static let unread = "UNREAD"
  static let important = "IMPORTANT"
  static let sent = "SENT"
  static let draft = "DRAFT"
  static let spam = "SPAM"
  static let trash = "TRASH"
}

/// someone mail is from or to.
struct Person: Hashable, Sendable, Identifiable, Codable {
  /// name shown, empty when unknown.
  var name: String
  /// address.
  var email: String

  var id: String { email.lowercased() }

  /// the name, else the address.
  var shownName: String { name.isEmpty ? email : name }

  /// this person as InboxCore's address rules take them.
  var mailbox: Mailbox { Mailbox(name: name, email: email) }
}

extension Person {
  /// a person from an InboxCore mailbox.
  init(_ mailbox: Mailbox) {
    self.init(name: mailbox.name, email: mailbox.email)
  }
}

/// a Gmail label with the app's settings for it.
struct MailLabel: Hashable, Sendable, Identifiable {
  /// label id.
  var id: String
  /// name shown.
  var name: String
  /// whether it is one of Gmail's system labels.
  var isSystem: Bool
  /// gmail's background color, `#rrggbb`.
  var color: String?
  /// whether it is listed in the menu.
  var sidebar: Bool
  /// whether its inbox mail folds into a bundle.
  var bundle: Bool
  /// the icon id, or nil for the colored circle.
  var icon: String?
  /// gmail's `labelListVisibility`, which decides whether it is listed by default.
  var visibility: String?
}

/// a list row's view of a thread: who, what, when, and its labels.
struct ThreadSummary: Hashable, Sendable, Identifiable, Codable {
  /// thread id.
  var id: String
  /// subject of its first message.
  var subject: String
  /// start of its newest message's text.
  var snippet: String
  /// its senders, oldest first, each once.
  var senders: [Person]
  /// when its newest received message came (InboxCore's `ThreadDates`).
  var lastDate: Date
  /// when the user's newest message in it went, as Sent dates it.
  var sentDate: Date
  /// how many messages it has.
  var messageCount: Int
  /// the union of its messages' labels.
  var labelIds: Set<String>
  /// whether one of its messages is a draft.
  var hasDraft: Bool
  /// its messages oldest first, each with whether Gmail holds it as a draft.
  var gmailMessages: [GmailThreadMessage] = []
  /// its latest history id.
  var historyId: String?
  /// whether one of its messages is encrypted.
  var encrypted = false
  /// each message's `Message-ID`, drafts included, for joining split encrypted replies
  /// (InboxCore's `JoinKeys`).
  var messageIds: [String] = []
  /// the ids its messages' `In-Reply-To` and `References` name; kept only when its subject is
  /// the hidden one.
  var answers: [String] = []
  /// when its earliest message came, which orders a joined row's threads.
  var firstDate = Date(epochMs: 0)
  /// its decrypted subject and text, once this device opened it.
  var preview: DecryptedPreview?

  // the decrypted preview stays out of the saved copy; the decrypted store has it.
  private enum CodingKeys: String, CodingKey {
    case id, subject, snippet, senders, lastDate, sentDate, messageCount, labelIds, hasDraft
    case gmailMessages
    case historyId, encrypted, messageIds, answers, firstDate
  }

  /// whether it has unread mail.
  var unread: Bool { labelIds.contains(SystemLabel.unread) }
  /// whether it is pinned (Gmail's star).
  var isPinned: Bool { labelIds.contains(SystemLabel.starred) }
  /// whether it is in the inbox.
  var inInbox: Bool { labelIds.contains(SystemLabel.inbox) }
  /// whether Gmail marked it important.
  var isImportant: Bool { labelIds.contains(SystemLabel.important) }
  /// whether it is in spam or trash.
  var isSpamOrTrash: Bool {
    labelIds.contains(SystemLabel.spam) || labelIds.contains(SystemLabel.trash)
  }
  /// the subject shown, with a stand-in for none; an encrypted thread's travels inside, so it is
  /// the decrypted one once this device opened it.
  var shownSubject: String {
    if encrypted && (subject == Pgp.obscuredSubject || subject.isEmpty) {
      preview.flatMap { $0.subject.isEmpty ? nil : $0.subject } ?? "Encrypted message"
    } else {
      subject.isEmpty ? "(no subject)" : subject
    }
  }

  /// the start of its text shown: the decrypted one for an encrypted thread, none until then.
  var shownSnippet: String {
    encrypted ? preview?.snippet ?? "" : snippet
  }
}

/// a thread summary as InboxCore's list model reads it.
struct ListedThread: ListThread, Hashable {
  /// the summary.
  var summary: ThreadSummary

  /// thread id.
  var id: String { summary.id }

  /// its labels, in a fixed order.
  var labelIds: [String] { summary.labelIds.sorted() }
}

/// one message of an open thread.
struct MailMessage: Hashable, Sendable, Identifiable {
  /// message id.
  var id: String
  /// sender.
  var from: Person
  /// `Reply-To` addresses.
  var replyTo: [Person] = []
  /// to recipients.
  var to: [Person]
  /// cc recipients.
  var cc: [Person]
  /// bcc recipients (only on the user's own mail).
  var bcc: [Person]
  /// when Gmail received it.
  var date: Date
  /// its subject.
  var subject: String
  /// start of its text.
  var snippet: String
  /// its readable parts (InboxCore's `Mime.extractBody`).
  var body: MessageBody
  /// whether it is unread.
  var unread: Bool
  /// whether it is a draft.
  var isDraft: Bool
  /// its `Message-ID` header, for replies.
  var messageIdHeader: String?
  /// its `References` header, for replies.
  var references: String?
  /// its `In-Reply-To` header, for replies.
  var inReplyTo: String?
  /// its `List-Unsubscribe` header.
  var listUnsubscribe: String?
  /// its `List-Unsubscribe-Post` header.
  var listUnsubscribePost: String?
  /// its lock and signature badge when it arrived or left encrypted; nil for plain mail.
  var lock: MessageLock?
  /// why mail this account sent went as is though a recipient had a key (`X-Inbox-Unencrypted`).
  var plainReason: PlainReason?
  /// the Gmail thread it is in, which a reply to it goes in; empty when unknown.
  var threadId = ""

  /// its plain text: the text part, else its snippet.
  var text: String { body.text ?? snippet }

  /// who a reply to it weighs.
  var participants: ReplyParticipants {
    ReplyParticipants(
      from: [from.mailbox], replyTo: replyTo.map(\.mailbox), to: to.map(\.mailbox),
      cc: cc.map(\.mailbox))
  }

  /// how it can be unsubscribed from, if its headers say.
  var unsubscribe: UnsubscribeOptions? {
    Unsubscribe.parseUnsubscribe(listUnsubscribe, listUnsubscribePost)
  }
}

/// one time a snooze or schedule sheet offers, and what it teaches the learned times.
struct TimeChoice: Identifiable, Hashable {
  /// stable key of the row.
  var id: String
  /// what the row says.
  var label: String
  /// the SF Symbol it shows.
  var symbol: String
  /// when it snoozes to or sends.
  var date: Date
  /// the time the learned counts take.
  var learnAt: Date
  /// the unshifted suggestion (`outbox.chosenAt`); nil for a time picked by hand.
  var chosenAt: Date?
  /// where it was picked.
  var source: SnoozeSource
  /// the suggestion's engine key, for `SnoozeSuggest.commit`.
  var keyId: String?
  /// whether a send time was learned rather than a default, which the schedule sheet marks.
  var learned = false
}

/// a calendar invite a message carries, with what the user's calendar says of it.
struct InviteCard: Hashable, Sendable {
  /// the invite as parsed.
  var invite: CalendarInvite
  /// the event the card is about.
  var event: CalendarEvent
  /// the user's entry among the attendees, or nil.
  var selfPerson: CalendarPerson?
  /// the answer so far: `ACCEPTED`, `TENTATIVE`, `DECLINED`, or nil.
  var answer: String?
  /// the same event in the user's Google Calendar, when it is there.
  var calendarEvent: GoogleCalendarEvent?
  /// the titles of the user's busy events it overlaps.
  var conflicts: [String] = []

  /// whether the user can answer: a request, in their calendar or with an organizer to mail.
  var canAnswer: Bool {
    invite.method == "REQUEST" && (calendarEvent?.selfResponse != nil || event.organizer != nil)
  }

  /// whether the organizer canceled it.
  var canceled: Bool { invite.method == "CANCEL" || event.status == "CANCELLED" }
}

/// where unsubscribing from a message stands, and what its control says, as Android's
/// `UnsubscribeStep`.
enum UnsubscribeStep: Hashable, Sendable {
  /// not started.
  case idle
  /// waiting on the request.
  case working
  /// the sender took the one-click request.
  case unsubscribed
  /// the request mail is on its way.
  case requested
  /// it didn't work.
  case failed
  /// gmail access has to be granted again first.
  case signIn
  /// there was no connection.
  case offline

  /// what the control says.
  var label: String {
    switch self {
    case .idle: "Unsubscribe"
    case .working: "Unsubscribing\u{2026}"
    case .unsubscribed: "Unsubscribed"
    case .requested: "Request sent"
    case .failed: "Couldn't unsubscribe"
    case .signIn: "Sign in again to unsubscribe"
    case .offline: "Can't unsubscribe offline"
    }
  }

  /// whether it didn't work, so it can be tried again.
  var isFailure: Bool { self == .failed || self == .signIn || self == .offline }
}

/// how a one-click unsubscribe request went.
enum OneClickResult: Sendable {
  /// the sender took it.
  case unsubscribed
  /// the sender refused it, or it failed.
  case failed
  /// gmail access has to be granted again first.
  case signIn
  /// there was no connection.
  case offline
}

/// an open thread: its summary's labels and every message, oldest first.
struct MailThread: Hashable, Sendable, Identifiable {
  /// thread id.
  var id: String
  /// subject of its first message.
  var subject: String
  /// its labels.
  var labelIds: Set<String>
  /// messages, oldest first.
  var messages: [MailMessage]
}

extension Todo {
  /// whether it is done.
  var done: Bool { state == .done }
}

/// a send the Outbox holds, with what its draft says.
struct ScheduledSend: Hashable, Sendable, Identifiable {
  /// the outbox doc.
  var doc: OutboxDoc
  /// the draft's subject.
  var subject: String
  /// the draft's recipients.
  var to: [Person]
  /// start of the draft's text.
  var snippet: String

  var id: String { doc.id }
}

/// which of a message's answers the composer starts as.
enum ComposeKind: Hashable, Sendable {
  case new
  case reply
  case replyAll
  case forward
}

/// a message being written, as the composer and drafts hold it, and as the device keeps it
/// (`DraftStore`).
struct Draft: Hashable, Sendable, Identifiable, Codable {
  /// the Gmail draft id, once saved.
  var draftId: String?
  /// gmail message id of the draft as last saved there; each save gives a new one.
  var messageId: String?
  /// the thread it answers in, if any.
  var threadId: String?
  /// the Gmail thread its saved draft is in; for a new message, Gmail's own thread for it.
  var draftThreadId: String?
  /// the outbox doc of its send, while one is written.
  var outboxId: String?
  /// the address it is sent from; nil for the account's default.
  var from: Person?
  /// to recipients.
  var to: [Person] = []
  /// cc recipients.
  var cc: [Person] = []
  /// bcc recipients.
  var bcc: [Person] = []
  /// subject.
  var subject = ""
  /// body, Markdown as the composer writes it.
  var body = ""
  /// the signature added below the body, Markdown; nil for none.
  var signature: String?
  /// `In-Reply-To` for a reply.
  var inReplyTo: String?
  /// `References` for a reply.
  var references: [String] = []
  /// the message a reply quotes below the signature.
  var quote: QuotedMessage?
  /// a local id for an unsaved draft.
  var localId = UUID().uuidString
  /// an iCalendar part sent beside the text (an invite's answer); nil for none.
  var calendar: CalendarPart?
  /// files sent with it.
  var attachments: [DraftAttachment] = []

  var id: String { draftId ?? localId }

  /// bytes the attachments add to the built message.
  var attachmentBytes: Int64 {
    attachments.reduce(0) { total, file in total + ComposeMime.encodedSize(Int64(file.data.count)) }
  }

  /// whether nothing was written, as Android's: no recipient, subject, text or file.
  var isEmpty: Bool {
    to.isEmpty && cc.isEmpty && bcc.isEmpty && subject.isEmpty && attachments.isEmpty
      && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  /// whether what the user writes differs from `other`.
  ///
  /// that is From, recipients, subject, text, quote and files, not ids or the signature the
  /// composer fills in.
  func typedDiffers(from other: Draft) -> Bool {
    from != other.from || to != other.to || cc != other.cc || bcc != other.bcc
      || subject != other.subject || body != other.body || quote != other.quote
      || attachments != other.attachments
  }
}

/// a file sent with a draft.
struct DraftAttachment: Hashable, Sendable, Identifiable, Codable {
  /// a local id.
  var id = UUID().uuidString
  /// file name shown to the recipient.
  var filename: String
  /// content type, such as `application/pdf`.
  var mimeType: String
  /// contents.
  var data: Data
  /// the `Content-ID` the body shows it by (`![alt](cid:…)`), for an image in the message; nil
  /// for a file attached.
  var contentId: String?
}

/// a list the app shows.
enum MailView: Hashable, Sendable {
  case inbox
  case snoozed
  case done
  case sent
  case drafts
  case spam
  case todos
  case outbox
  case label(String)
  case search(String)

  /// whether it is a search.
  var isSearch: Bool {
    if case .search = self { true } else { false }
  }

  /// the views with a tab of their own, in the tab bar's order.
  ///
  /// it holds Todos while todos show, else Done. The bar holds five tabs with More and search; a
  /// sixth would go into the system's own More.
  static func tabViews(todos: Bool) -> [MailView] {
    [.inbox, .snoozed, todos ? .todos : .done]
  }

  /// the fixed views listed under More, in its order, after Done while todos show; the Outbox goes
  /// after Drafts while it is due.
  static let moreViews: [MailView] = [.sent, .drafts, .spam]

  /// the name shown for a fixed view.
  var fixedTitle: String? {
    switch self {
    case .inbox: "Inbox"
    case .snoozed: "Snoozed"
    case .done: "Done"
    case .sent: "Sent"
    case .drafts: "Drafts"
    case .spam: "Spam"
    case .todos: "Todos"
    case .outbox: "Outbox"
    case .label, .search: nil
    }
  }

  /// the SF Symbol shown for a fixed view.
  var symbol: String {
    switch self {
    case .inbox: "tray"
    case .snoozed: "clock"
    case .done: "checkmark"
    case .sent: "paperplane"
    case .drafts: "doc.text"
    case .spam: "exclamationmark.octagon"
    case .todos: "checkmark.circle"
    case .outbox: "tray.and.arrow.up"
    case .label: "tag"
    case .search: "magnifyingglass"
    }
  }
}

/// what Settings shows of the mail saved on this device for reading offline.
struct SavedMailInfo: Hashable, Sendable {
  /// threads saved.
  var count = 0
  /// days of mail saved besides the inbox.
  var days = OfflineSet.defaultDays
  /// whether a whole rebuild filled the copy.
  var filled = false
  /// whether the saved records and settings were read.
  var loaded = false
}

/// a thread this device holds, with what offline search looks in beyond its row.
struct SavedSearchThread: Sendable {
  /// its row.
  var summary: ThreadSummary
  /// its recipients, text and attachments, when its body is saved.
  var saved: SavedText?
}

/// a page of a list's threads.
struct ThreadPage: Sendable {
  /// the threads, newest first.
  var threads: [ThreadSummary]
  /// token for the next page; nil on the last.
  var nextPageToken: String?
}

/// what Firestore holds for the account, as one value the listeners keep current.
struct AccountState: Sendable, Equatable {
  /// snoozes by thread id.
  var snoozes: [String: ThreadSnoozeDoc] = [:]
  /// todos of their own, tombstones left out.
  var todos: [Todo] = []
  /// todos on emails, by thread id, tombstones left out.
  var emailTodos: [String: EmailTodo] = [:]
  /// scheduled sends.
  var outbox: [OutboxDoc] = []
  /// synced settings.
  var settings = AccountSettings()
  /// label settings by label id.
  var labelPrefs: [String: JSONValue] = [:]
  /// learned snooze times (`meta/snoozeStats`).
  var snoozeStats = SnoozeStatsWire.sharedFromWire(nil)
  /// learned send times (`meta/sendStats`).
  var sendStats = SnoozeStatsWire.sharedFromWire(nil)
  /// whether `users/{uid}` has been read.
  var profileLoaded = false
  /// whether the todos have been read.
  var todosLoaded = false
  /// whether the server's copy of the Outbox has been read (not only the device's cache).
  var outboxLoaded = false
  /// the account's @hafa.cc address (`address`), when it has one.
  var hafaAddress: String?
  /// whether that address's setup finished (`addressSetup.status` is `active`).
  var addressActive = false
  /// how far setting up that address got (`addressSetup`), when it has one.
  var addressSetup: SetupState?
  /// the Google profile's name (`displayName`).
  var displayName: String?
  /// the OpenPGP key record (`pgp`), when encryption is set up.
  var pgp: PgpRecord?
  /// when the user last typed or applied each tag or label (`meta/tagUses`), epoch milliseconds
  /// by tag key.
  var tagUses: [String: Int64] = [:]
}
