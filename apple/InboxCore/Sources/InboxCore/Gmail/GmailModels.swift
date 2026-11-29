import Foundation

// gmail's REST shapes, as Android's :core gmail/GmailModels.kt has them. Every field Gmail may
// leave out is optional, and unknown fields are ignored.

/// one header of a Gmail message part.
public struct GmailHeader: Codable, Sendable, Hashable {
  /// header name.
  public var name: String
  /// header value, unfolded.
  public var value: String

  /// a header with this name and value.
  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

/// body of a Gmail message part: inline base64url data, or an attachment id to fetch it by.
public struct GmailPartBody: Codable, Sendable, Hashable {
  /// id to fetch the data by when it isn't inline.
  public var attachmentId: String?
  /// size in bytes.
  public var size: Int64?
  /// Base64url data when inline.
  public var data: String?

  /// a body with these fields.
  public init(attachmentId: String? = nil, size: Int64? = nil, data: String? = nil) {
    self.attachmentId = attachmentId
    self.size = size
    self.data = data
  }
}

/// a node of a Gmail message's MIME tree.
public struct GmailMessagePart: Codable, Sendable, Hashable {
  /// position in the tree, such as `0.1`.
  public var partId: String?
  /// MIME type.
  public var mimeType: String?
  /// attachment file name; empty for body parts.
  public var filename: String?
  /// the part's headers.
  public var headers: [GmailHeader]?
  /// the part's own content.
  public var body: GmailPartBody?
  /// child parts of a multipart.
  public var parts: [GmailMessagePart]?

  /// a part with these fields.
  public init(
    partId: String? = nil, mimeType: String? = nil, filename: String? = nil,
    headers: [GmailHeader]? = nil, body: GmailPartBody? = nil, parts: [GmailMessagePart]? = nil
  ) {
    self.partId = partId
    self.mimeType = mimeType
    self.filename = filename
    self.headers = headers
    self.body = body
    self.parts = parts
  }

  /// the first header with this name, matched without regard to case.
  public func header(_ name: String) -> String? {
    headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
  }
}

/// a Gmail message as `messages.get` and `threads.get` return it.
public struct GmailMessage: Codable, Sendable, Hashable, Identifiable {
  /// message id.
  public var id: String
  /// id of its thread.
  public var threadId: String?
  /// labels on the message.
  public var labelIds: [String]?
  /// start of the text, HTML-escaped.
  public var snippet: String?
  /// history id of its last change.
  public var historyId: String?
  /// when Gmail received it, epoch milliseconds as a decimal string.
  public var internalDate: String?
  /// the MIME tree, for the `full` and `metadata` formats.
  public var payload: GmailMessagePart?
  /// approximate size in bytes.
  public var sizeEstimate: Int64?
  /// the whole RFC 822 message, base64url, for the `raw` format.
  public var raw: String?

  /// a message with these fields.
  public init(
    id: String, threadId: String? = nil, labelIds: [String]? = nil, snippet: String? = nil,
    historyId: String? = nil, internalDate: String? = nil, payload: GmailMessagePart? = nil,
    sizeEstimate: Int64? = nil, raw: String? = nil
  ) {
    self.id = id
    self.threadId = threadId
    self.labelIds = labelIds
    self.snippet = snippet
    self.historyId = historyId
    self.internalDate = internalDate
    self.payload = payload
    self.sizeEstimate = sizeEstimate
    self.raw = raw
  }

  /// when Gmail received it, epoch milliseconds; nil when Gmail didn't say.
  public var receivedAt: Int64? { internalDate.flatMap { Int64($0) } }
}

/// a Gmail thread as `threads.get` returns it.
public struct GmailThread: Codable, Sendable, Hashable, Identifiable {
  /// thread id.
  public var id: String
  /// history id of its last change.
  public var historyId: String?
  /// start of the newest message's text.
  public var snippet: String?
  /// messages, oldest first.
  public var messages: [GmailMessage]?

  /// a thread with these fields.
  public init(
    id: String, historyId: String? = nil, snippet: String? = nil, messages: [GmailMessage]? = nil
  ) {
    self.id = id
    self.historyId = historyId
    self.snippet = snippet
    self.messages = messages
  }
}

/// one entry of `threads.list`.
public struct GmailThreadStub: Codable, Sendable, Hashable {
  /// thread id.
  public var id: String
  /// start of the newest message's text.
  public var snippet: String?
  /// history id of its last change.
  public var historyId: String?

  /// a stub with these fields.
  public init(id: String, snippet: String? = nil, historyId: String? = nil) {
    self.id = id
    self.snippet = snippet
    self.historyId = historyId
  }
}

/// a page of `threads.list`.
public struct GmailThreadList: Codable, Sendable, Hashable {
  /// threads on this page.
  public var threads: [GmailThreadStub]?
  /// token for the next page; nil on the last.
  public var nextPageToken: String?
  /// gmail's estimate of the total matches.
  public var resultSizeEstimate: Int64?
}

/// one entry of `messages.list`.
public struct GmailMessageStub: Codable, Sendable, Hashable {
  /// message id.
  public var id: String
  /// id of its thread.
  public var threadId: String?

  /// an entry for message `id` of thread `threadId`.
  public init(id: String, threadId: String? = nil) {
    self.id = id
    self.threadId = threadId
  }
}

/// a page of `messages.list`.
public struct GmailMessageList: Codable, Sendable, Hashable {
  /// messages on this page.
  public var messages: [GmailMessageStub]?
  /// token for the next page; nil on the last.
  public var nextPageToken: String?

  /// a page with these messages.
  public init(messages: [GmailMessageStub]? = nil, nextPageToken: String? = nil) {
    self.messages = messages
    self.nextPageToken = nextPageToken
  }
}

/// a label's colors as Gmail stores them.
public struct GmailLabelColor: Codable, Sendable, Hashable {
  /// text color, `#rrggbb`.
  public var textColor: String?
  /// background color, `#rrggbb`.
  public var backgroundColor: String?

  /// colors with these values.
  public init(textColor: String? = nil, backgroundColor: String? = nil) {
    self.textColor = textColor
    self.backgroundColor = backgroundColor
  }
}

/// a Gmail label from `labels.list` or `labels.get`.
public struct GmailLabel: Codable, Sendable, Hashable, Identifiable {
  /// label id.
  public var id: String
  /// display name; `/` separates nesting.
  public var name: String
  /// `system` or `user`.
  public var type: String?
  /// `labelShow`, `labelShowIfUnread` or `labelHide`.
  public var labelListVisibility: String?
  /// colors, when the user set them.
  public var color: GmailLabelColor?
  /// threads with the label.
  public var threadsTotal: Int64?
  /// unread threads with the label.
  public var threadsUnread: Int64?

  /// a label with these fields.
  public init(
    id: String, name: String, type: String? = "user", labelListVisibility: String? = nil,
    color: GmailLabelColor? = nil, threadsTotal: Int64? = nil, threadsUnread: Int64? = nil
  ) {
    self.id = id
    self.name = name
    self.type = type
    self.labelListVisibility = labelListVisibility
    self.color = color
    self.threadsTotal = threadsTotal
    self.threadsUnread = threadsUnread
  }
}

/// the `labels.list` response.
public struct GmailLabelList: Codable, Sendable, Hashable {
  /// every label.
  public var labels: [GmailLabel]?
}

/// a message as a history record lists it.
public struct GmailHistoryMessage: Codable, Sendable, Hashable {
  /// the message.
  public var message: GmailMessage
  /// labels added or removed, for a label change.
  public var labelIds: [String]?
}

/// one record of `history.list`, reduced to the message and label changes this app reads.
public struct GmailHistoryRecord: Codable, Sendable, Hashable {
  /// history id of the record.
  public var id: String
  /// messages added.
  public var messagesAdded: [GmailHistoryMessage]?
  /// label additions.
  public var labelsAdded: [GmailHistoryMessage]?
  /// label removals.
  public var labelsRemoved: [GmailHistoryMessage]?
  /// messages deleted for good.
  public var messagesDeleted: [GmailHistoryMessage]?
}

/// a page of `history.list`.
public struct GmailHistoryList: Codable, Sendable, Hashable {
  /// records on this page.
  public var history: [GmailHistoryRecord]?
  /// token for the next page; nil on the last.
  public var nextPageToken: String?
  /// the mailbox's current history id.
  public var historyId: String?
}

/// the `messages.attachments.get` response.
public struct GmailAttachment: Codable, Sendable, Hashable {
  /// content, base64url.
  public var data: String?
  /// size in bytes.
  public var size: Int64?
}

/// the `getProfile` response.
public struct GmailProfile: Codable, Sendable, Hashable {
  /// the account's address.
  public var emailAddress: String
  /// the mailbox's current history id.
  public var historyId: String?
}

/// one send-as address from `settings.sendAs.list`.
public struct GmailSendAs: Codable, Sendable, Hashable {
  /// the address.
  public var sendAsEmail: String
  /// name sent with it.
  public var displayName: String?
  /// whether it is the account's own address.
  public var isPrimary: Bool?
  /// whether Gmail sends from it by default.
  public var isDefault: Bool?
  /// `accepted` once Gmail verified the alias; absent for the primary address.
  public var verificationStatus: String?

  /// an address with these fields.
  public init(
    sendAsEmail: String, displayName: String? = nil, isPrimary: Bool? = nil,
    isDefault: Bool? = nil, verificationStatus: String? = nil
  ) {
    self.sendAsEmail = sendAsEmail
    self.displayName = displayName
    self.isPrimary = isPrimary
    self.isDefault = isDefault
    self.verificationStatus = verificationStatus
  }

  /// whether Gmail lets the account send as this address.
  public var usable: Bool { isPrimary == true || verificationStatus == "accepted" }
}

/// the `settings.sendAs.list` response.
public struct GmailSendAsList: Codable, Sendable, Hashable {
  /// every send-as address.
  public var sendAs: [GmailSendAs]?
}

/// a Gmail draft: its id and message.
public struct GmailDraft: Codable, Sendable, Hashable, Identifiable {
  /// draft id.
  public var id: String
  /// the draft's message.
  public var message: GmailMessage?
}

/// a page of `drafts.list`.
public struct GmailDraftList: Codable, Sendable, Hashable {
  /// drafts on this page.
  public var drafts: [GmailDraft]?
  /// token for the next page; nil on the last.
  public var nextPageToken: String?
}

/// gmail's JSON error body.
struct GoogleErrorBody: Decodable {
  var error: GoogleErrorDetail?
}

/// the `error` object of Google's JSON error body.
struct GoogleErrorDetail: Decodable {
  var message: String?
  var errors: [GoogleErrorReason]?
  var details: [GoogleErrorReason]?
}

/// one entry of a Google error's `errors` or `details` list.
struct GoogleErrorReason: Decodable {
  var reason: String?
}
