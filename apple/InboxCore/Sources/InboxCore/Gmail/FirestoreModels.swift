import Foundation

// the Firestore documents under users/{uid} the app reads and writes (docs/design.md, "Firestore";
// firebase/firestore.rules holds them to these shapes). Each is read from a document's fields as
// JSON values (timestamps as epoch milliseconds) and written back as plain values the Firestore SDK
// takes, so this package needs no Firestore of its own.

/// a thread's snooze: `users/{uid}/threads/{threadId}`.
public struct ThreadSnoozeDoc: Sendable, Hashable {
  /// when it wakes, a local `YYYY-MM-DDTHH:mm:ss`; nil when not snoozed.
  public var snoozeUntil: String?
  /// the thread's latest history id when it was snoozed.
  public var snoozeWatermark: String?

  /// a snooze with these fields.
  public init(snoozeUntil: String?, snoozeWatermark: String?) {
    self.snoozeUntil = snoozeUntil
    self.snoozeWatermark = snoozeWatermark
  }

  /// the doc read from its fields; a malformed wake time reads as none.
  public init(fields: [String: JSONValue]) {
    snoozeUntil = fields["snoozeUntil"]?.stringValue.flatMap { LocalTime.isLocalIso($0) ? $0 : nil }
    snoozeWatermark = fields["snoozeWatermark"]?.stringValue
  }

  /// the fields to write.
  public var fields: [String: JSONValue] {
    [
      "snoozeUntil": snoozeUntil.map(JSONValue.string) ?? .null,
      "snoozeWatermark": snoozeWatermark.map(JSONValue.string) ?? .null,
    ]
  }

  /// this snooze as the snooze rules take it, its wake time read in `timeZone`.
  public func snoozeDoc(timeZone: TimeZone = .current) -> SnoozeDoc {
    SnoozeDoc(
      snoozeUntil: snoozeUntil.flatMap { until in LocalTime.toEpoch(until, timeZone: timeZone) },
      snoozeWatermark: snoozeWatermark)
  }
}

/// where a scheduled send stands.
public enum OutboxStatus: String, Sendable, Hashable, CaseIterable {
  /// waiting for its time.
  case waiting
  /// being sent.
  case sending
  /// failed for now; the server tries again.
  case retrying
  /// held until the user acts.
  case blocked
  /// sent.
  case sent
  /// failed for good.
  case failed
}

/// how the server sent a message.
public enum SendRoute: String, Sendable, Hashable, CaseIterable {
  /// through the Gmail API.
  case gmail
  /// through Resend, for @hafa.cc addresses.
  case resend
}

/// what a blocked send waits for.
public enum BlockedOn: String, Sendable, Hashable, CaseIterable {
  /// the user signing in again.
  case signIn = "sign-in"
  /// sending from @hafa.cc being set up.
  case resend
}

/// a scheduled send: `users/{uid}/outbox/{id}`.
public struct OutboxDoc: Sendable, Hashable, Identifiable {
  /// the doc id.
  public var id: String
  /// the Gmail draft it sends.
  public var draftId: String
  /// the From address.
  public var from: String
  /// the thread it replies in, if any.
  public var threadId: String?
  /// where it stands.
  public var status: OutboxStatus
  /// when it goes, epoch milliseconds.
  public var sendAt: Int64
  /// the suggestion picked, epoch milliseconds; nil when typed or for undo.
  public var chosenAt: Int64?
  /// the server's error code, when it failed.
  public var errorCode: String?
  /// the server's error message, when it failed.
  public var errorMessage: String?
  /// when it went, epoch milliseconds.
  public var sentAt: Int64?
  /// how it went, once the server chose.
  public var via: SendRoute?
  /// resend only: whether the Sent copy is in Gmail yet.
  public var filed: Bool?
  /// when the server tries again while retrying, epoch milliseconds.
  public var nextAttemptAt: Int64?
  /// why the last attempt didn't go: `lastError.code`.
  public var lastErrorCode: String?
  /// why the last attempt didn't go, readable: `lastError.message`.
  public var lastErrorMessage: String?
  /// what a blocked send waits for.
  public var blockedOn: BlockedOn?

  /// a send with these fields.
  public init(
    id: String, draftId: String, from: String, threadId: String? = nil,
    status: OutboxStatus = .waiting, sendAt: Int64, chosenAt: Int64? = nil,
    errorCode: String? = nil, errorMessage: String? = nil, sentAt: Int64? = nil,
    via: SendRoute? = nil, filed: Bool? = nil, nextAttemptAt: Int64? = nil,
    lastErrorCode: String? = nil, lastErrorMessage: String? = nil, blockedOn: BlockedOn? = nil
  ) {
    self.id = id
    self.draftId = draftId
    self.from = from
    self.threadId = threadId
    self.status = status
    self.sendAt = sendAt
    self.chosenAt = chosenAt
    self.errorCode = errorCode
    self.errorMessage = errorMessage
    self.sentAt = sentAt
    self.via = via
    self.filed = filed
    self.nextAttemptAt = nextAttemptAt
    self.lastErrorCode = lastErrorCode
    self.lastErrorMessage = lastErrorMessage
    self.blockedOn = blockedOn
  }

  /// the doc read from its id and fields; nil without a draft or a send time.
  ///
  /// An unknown status reads as waiting.
  public init?(id: String, fields: [String: JSONValue]) {
    guard let draftId = fields["draftId"]?.stringValue, let sendAt = fields["sendAt"]?.int64Value
    else { return nil }
    self.id = id
    self.draftId = draftId
    self.sendAt = sendAt
    from = fields["from"]?.stringValue ?? ""
    threadId = fields["threadId"]?.stringValue
    status =
      fields["status"]?.stringValue.flatMap { OutboxStatus(rawValue: $0.lowercased()) } ?? .waiting
    chosenAt = fields["chosenAt"]?.int64Value
    errorCode = fields["error"]?["code"]?.stringValue
    errorMessage = fields["error"]?["message"]?.stringValue
    sentAt = fields["sentAt"]?.int64Value
    via = fields["via"]?.stringValue.flatMap(SendRoute.init(rawValue:))
    filed = fields["filed"]?.boolValue
    nextAttemptAt = fields["nextAttemptAt"]?.int64Value
    lastErrorCode = fields["lastError"]?["code"]?.stringValue
    lastErrorMessage = fields["lastError"]?["message"]?.stringValue
    blockedOn = fields["blockedOn"]?.stringValue.flatMap(BlockedOn.init(rawValue:))
  }

  /// whether it is still to go.
  public var unsent: Bool { status != .sent }
}

/// whether images in mail load at once or wait for a tap.
public enum ImagePolicy: String, Sendable, Hashable, CaseIterable {
  /// wait for a tap.
  case ask
  /// load at once.
  case always
}

/// the synced settings: `users/{uid}.settings`, each missing field at its default.
public struct AccountSettings: Sendable, Hashable {
  /// the signature, styled text as the body is.
  public var signature: String?
  /// the default From address.
  public var sendAsDefault: String?
  /// whether images load at once.
  public var images: ImagePolicy
  /// whether suggested send times move a little.
  public var varySendTimes: Bool
  /// how far they may move, in minutes (1–30).
  public var varySendMaxMinutes: Int
  /// the color theme's id.
  public var theme: String
  /// whether todos show among the mail.
  public var showTodos: Bool
  /// whether mail landing in a bundle skips its notification.
  public var quietBundles: Bool
  /// whether Send on a reply also marks its thread done.
  public var sendMarksDone: Bool
  /// lower-cased sender addresses whose images always show (`imageSenders`).
  public var imageSenders: Set<String>

  /// settings with these values, each defaulting as the docs say.
  public init(
    signature: String? = nil, sendAsDefault: String? = nil, images: ImagePolicy = .ask,
    varySendTimes: Bool = true, varySendMaxMinutes: Int = 10, theme: String = "green",
    showTodos: Bool = true, quietBundles: Bool = false, sendMarksDone: Bool = false,
    imageSenders: Set<String> = []
  ) {
    self.signature = signature
    self.sendAsDefault = sendAsDefault
    self.images = images
    self.varySendTimes = varySendTimes
    self.varySendMaxMinutes = varySendMaxMinutes
    self.theme = theme
    self.showTodos = showTodos
    self.quietBundles = quietBundles
    self.sendMarksDone = sendMarksDone
    self.imageSenders = imageSenders
  }

  /// the settings read from the `settings` map; anything missing or malformed reads as its default.
  public init(fields: [String: JSONValue]) {
    self.init()
    signature = fields["signature"]?.stringValue
    sendAsDefault = fields["sendAsDefault"]?.stringValue
    images = fields["images"]?.stringValue.flatMap(ImagePolicy.init(rawValue:)) ?? .ask
    varySendTimes = fields["varySendTimes"]?.boolValue ?? true
    varySendMaxMinutes = fields["varySendMaxMinutes"]?.intValue.map { min(30, max(1, $0)) } ?? 10
    theme =
      fields["theme"]?.stringValue.flatMap { Self.themes.contains($0) ? $0 : nil } ?? "green"
    showTodos = fields["showTodos"]?.boolValue ?? true
    quietBundles = fields["quietBundles"]?.boolValue ?? false
    sendMarksDone = fields["sendMarksDone"]?.boolValue ?? false
    imageSenders = Set(
      (fields["imageSenders"]?.objectValue ?? [:]).filter { _, value in value == .bool(true) }.keys)
  }

  /// the theme ids the rules accept.
  public static let themes = ["green", "blue", "plum", "clay", "slate"]

  /// the `settings` map to write.
  public var fields: [String: JSONValue] {
    [
      "signature": signature.map(JSONValue.string) ?? .null,
      "sendAsDefault": sendAsDefault.map(JSONValue.string) ?? .null,
      "images": .string(images.rawValue), "varySendTimes": .bool(varySendTimes),
      "varySendMaxMinutes": .number(Double(varySendMaxMinutes)), "theme": .string(theme),
      "showTodos": .bool(showTodos), "quietBundles": .bool(quietBundles),
      "sendMarksDone": .bool(sendMarksDone),
      "imageSenders": .object(
        Dictionary(uniqueKeysWithValues: imageSenders.map { address in (address, .bool(true)) })),
    ]
  }
}
