import Foundation

/// options for `threads.list`.
public struct ThreadListOptions: Sendable, Hashable {
  /// labels every thread must have.
  public var labelIds: [String]
  /// gmail search query.
  public var query: String?
  /// token of the page to fetch; nil for the first.
  public var pageToken: String?
  /// threads per page.
  public var maxResults: Int
  /// whether spam and trash count.
  public var includeSpamTrash: Bool

  /// options with these values.
  public init(
    labelIds: [String] = [], query: String? = nil, pageToken: String? = nil, maxResults: Int = 50,
    includeSpamTrash: Bool = false
  ) {
    self.labelIds = labelIds
    self.query = query
    self.pageToken = pageToken
    self.maxResults = maxResults
    self.includeSpamTrash = includeSpamTrash
  }
}

/// the Gmail REST calls the app makes, straight from the device with the user's token, as
/// Android's `GmailClient` does: every call but `drafts.send` waits for its turn from ``pacer``, a
/// write as `action` and a read at the priority it is given (`visible` by default).
public struct GmailClient: Sendable {
  static let base = "https://gmail.googleapis.com/gmail/v1/users/me"
  static let uploadBase = "https://gmail.googleapis.com/upload/gmail/v1/users/me"
  /// the headers a list row reads, for a `metadata` thread read.
  static let metadataHeaders = [
    "From", "Subject", "To", "Cc", "Content-Type", "Message-ID", "In-Reply-To", "References",
  ]
  /// the headers ``getMessageRecipients(id:priority:)`` reads.
  static let recipientHeaders = ["From", "Reply-To", "To", "Cc"]
  /// the parts of a `metadata` thread read that list rows use.
  static let metadataFields =
    "id,historyId,snippet,messages(id,threadId,labelIds,snippet,historyId,internalDate,"
    + "payload(mimeType,headers))"

  private let tokens: any TokenSource
  private let transport: any HTTPTransport

  /// the pacing every call but `drafts.send` waits for.
  public let pacer: GmailPacer

  /// a client calling Gmail with tokens from `tokens` over `transport`, paced by `pacer`.
  public init(
    tokens: any TokenSource, transport: any HTTPTransport = URLSessionTransport(),
    pacer: GmailPacer = GmailPacer()
  ) {
    self.tokens = tokens
    self.transport = transport
    self.pacer = pacer
  }

  // `paced` false only for `drafts.send`, tried once: a usage limit could otherwise send it twice.
  private func call(
    _ method: String, _ path: String, json: Data? = nil, upload: Bool = false,
    contentType: String = "application/json", priority: CallPriority = .action,
    paced: Bool = true
  ) async throws -> Data {
    let request: @Sendable () async throws -> Data = { [tokens, transport] in
      try await googleRequest(
        tokens: tokens, transport: transport, method: method,
        url: (upload ? Self.uploadBase : Self.base) + path, body: json, contentType: contentType)
    }
    if !paced {
      return try await request()
    } else if method == "GET" {
      return try await pacer.perform(priority: priority, isRead: true, request)
    } else {
      return try await pacer.perform(priority: .action, isRead: false, request)
    }
  }

  private func get<Result: Decodable>(_ path: String, priority: CallPriority) async throws
    -> Result
  {
    try googleDecoder.decode(Result.self, from: try await call("GET", path, priority: priority))
  }

  private func encoded(_ value: some Encodable) throws -> Data {
    try JSONEncoder().encode(value)
  }

  /// one page of threads matching labels and a search.
  public func listThreads(_ options: ThreadListOptions, priority: CallPriority = .visible)
    async throws -> GmailThreadList
  {
    var parameters = options.labelIds.map { ("labelIds", $0) }
    if let query = options.query, !query.isEmpty { parameters.append(("q", query)) }
    if let token = options.pageToken { parameters.append(("pageToken", token)) }
    parameters.append(("maxResults", String(options.maxResults)))
    if options.includeSpamTrash { parameters.append(("includeSpamTrash", "true")) }
    return try await get("/threads?\(queryString(parameters))", priority: priority)
  }

  /// a thread with headers only (`full` false) or with bodies.
  public func getThread(id: String, full: Bool, priority: CallPriority = .visible)
    async throws -> GmailThread
  {
    var parameters = [("format", full ? "full" : "metadata")]
    if !full {
      parameters += Self.metadataHeaders.map { ("metadataHeaders", $0) }
      parameters.append(("fields", Self.metadataFields))
    }
    return try await get(
      "/threads/\(queryEncoded(id))?\(queryString(parameters))", priority: priority)
  }

  /// one message's `From`, `Reply-To`, `To` and `Cc` headers only, for whom an answer reaches.
  public func getMessageRecipients(id: String, priority: CallPriority = .visible) async throws
    -> GmailMessage
  {
    let parameters =
      [("format", "metadata")] + Self.recipientHeaders.map { ("metadataHeaders", $0) }
      + [("fields", "id,payload(headers)")]
    return try await get(
      "/messages/\(queryEncoded(id))?\(queryString(parameters))", priority: priority)
  }

  /// one message with its whole MIME tree.
  public func getMessage(id: String, priority: CallPriority = .visible) async throws
    -> GmailMessage
  {
    try await get("/messages/\(queryEncoded(id))?format=full", priority: priority)
  }

  /// one message as its whole RFC 822 text (`raw`, base64url), with its ids and labels, for
  /// decrypting it.
  public func getRawMessage(id: String, priority: CallPriority = .visible) async throws
    -> GmailMessage
  {
    try await get("/messages/\(queryEncoded(id))?format=raw", priority: priority)
  }

  /// one page of messages matching a search, newest first.
  public func listMessages(
    query: String, pageToken: String? = nil, maxResults: Int = 50,
    priority: CallPriority = .visible
  ) async throws -> GmailMessageList {
    var parameters = [("q", query), ("maxResults", String(maxResults))]
    if let pageToken { parameters.append(("pageToken", pageToken)) }
    return try await get("/messages?\(queryString(parameters))", priority: priority)
  }

  /// add and remove labels on every message of a thread.
  public func modifyThread(id: String, add: [String], remove: [String]) async throws {
    struct Body: Encodable {
      var addLabelIds: [String]
      var removeLabelIds: [String]
    }
    _ = try await call(
      "POST", "/threads/\(queryEncoded(id))/modify",
      json: encoded(Body(addLabelIds: add, removeLabelIds: remove)))
  }

  /// make a Gmail filter; returns it as Gmail stored it.
  public func createFilter(_ filter: GmailFilter) async throws -> GmailFilter {
    try googleDecoder.decode(
      GmailFilter.self, from: try await call("POST", "/settings/filters", json: encoded(filter)))
  }

  /// every Gmail filter of the account.
  public func listFilters(priority: CallPriority = .visible) async throws -> [GmailFilter] {
    struct List: Decodable {
      var filter: [GmailFilter]?
    }
    let list: List = try await get("/settings/filters", priority: priority)
    return list.filter ?? []
  }

  /// delete a filter.
  public func deleteFilter(id: String) async throws {
    _ = try await call("DELETE", "/settings/filters/\(queryEncoded(id))")
  }

  private struct LabelWrite: Encodable {
    var name: String?
    var labelListVisibility: String?
    var messageListVisibility: String?
    var color: LabelColorInput?
  }

  /// make a user label, listed and shown, in `color` when given.
  public func createLabel(name: String, color: LabelColorInput?) async throws -> GmailLabel {
    try googleDecoder.decode(
      GmailLabel.self,
      from: try await call(
        "POST", "/labels",
        json: encoded(
          LabelWrite(
            name: name, labelListVisibility: "labelShow", messageListVisibility: "show",
            color: color))))
  }

  /// rename a label or change its colors; nil leaves that part as it is.
  public func updateLabel(id: String, name: String?, color: LabelColorInput?) async throws
    -> GmailLabel
  {
    try googleDecoder.decode(
      GmailLabel.self,
      from: try await call(
        "PATCH", "/labels/\(queryEncoded(id))", json: encoded(LabelWrite(name: name, color: color)))
    )
  }

  /// the addresses mail may be forwarded to: those whose owner accepted.
  public func listForwardingAddresses(priority: CallPriority = .visible) async throws -> [String] {
    struct Address: Decodable {
      var forwardingEmail: String?
      var verificationStatus: String?
    }
    struct List: Decodable {
      var forwardingAddresses: [Address]?
    }
    let list: List = try await get("/settings/forwardingAddresses", priority: priority)
    return (list.forwardingAddresses ?? []).compactMap { address in
      address.verificationStatus == "accepted" ? address.forwardingEmail : nil
    }
  }

  /// every label of the account, without counts.
  public func listLabels(priority: CallPriority = .visible) async throws -> [GmailLabel] {
    let list: GmailLabelList = try await get("/labels", priority: priority)
    return list.labels ?? []
  }

  /// one label with its thread counts.
  public func getLabel(id: String, priority: CallPriority = .visible) async throws
    -> GmailLabel
  {
    try await get("/labels/\(queryEncoded(id))", priority: priority)
  }

  /// message and label changes since a history id, one page.
  public func listHistory(
    startHistoryId: String, pageToken: String? = nil, maxResults: Int = 500,
    types: [String] = ["messageAdded", "labelAdded"], priority: CallPriority = .visible
  ) async throws -> GmailHistoryList {
    var parameters = [("startHistoryId", startHistoryId)]
    parameters += types.map { ("historyTypes", $0) }
    parameters.append(("maxResults", String(maxResults)))
    if let pageToken { parameters.append(("pageToken", pageToken)) }
    return try await get("/history?\(queryString(parameters))", priority: priority)
  }

  /// an attachment's base64url data.
  public func getAttachment(
    messageId: String, attachmentId: String, priority: CallPriority = .visible
  ) async throws -> String {
    let attachment: GmailAttachment = try await get(
      "/messages/\(queryEncoded(messageId))/attachments/\(queryEncoded(attachmentId))",
      priority: priority)
    return attachment.data ?? ""
  }

  /// the account's address and current history id.
  public func getProfile(priority: CallPriority = .visible) async throws -> GmailProfile {
    try await get("/profile", priority: priority)
  }

  /// the account's send-as addresses, verified or not.
  public func listSendAs(priority: CallPriority = .visible) async throws -> [GmailSendAs] {
    let list: GmailSendAsList = try await get("/settings/sendAs", priority: priority)
    return list.sendAs ?? []
  }

  // media upload takes the whole message (up to 35 MB) where a JSON `raw` body is capped far lower.
  private func uploadDraft(
    method: String, path: String, draftId: String?, threadId: String?, mime: String
  )
    async throws -> GmailDraft
  {
    struct MessageRef: Encodable { var threadId: String? }
    struct Metadata: Encodable {
      var id: String?
      var message: MessageRef
    }
    let boundary = "draft_\(UUID().uuidString)"
    let metadata = String(
      decoding: try encoded(Metadata(id: draftId, message: MessageRef(threadId: threadId))),
      as: UTF8.self)
    let body = [
      "--\(boundary)", "Content-Type: application/json; charset=UTF-8", "", metadata,
      "--\(boundary)", "Content-Type: message/rfc822", "", DraftFrom.withDraftFrom(mime),
      "--\(boundary)--",
    ].joined(separator: "\r\n")
    let data = try await call(
      method, "\(path)?uploadType=multipart", json: Data(body.utf8), upload: true,
      contentType: "multipart/related; boundary=\(boundary)")
    return try googleDecoder.decode(GmailDraft.self, from: data)
  }

  /// save a built message (CRLF text) as a new draft, in `threadId` for a reply.
  public func createDraft(mime: String, threadId: String?) async throws -> GmailDraft {
    try await uploadDraft(
      method: "POST", path: "/drafts", draftId: nil, threadId: threadId, mime: mime)
  }

  /// replace a draft's message, keeping its id.
  public func updateDraft(id: String, mime: String, threadId: String?) async throws -> GmailDraft {
    try await uploadDraft(
      method: "PUT", path: "/drafts/\(queryEncoded(id))", draftId: id, threadId: threadId,
      mime: mime)
  }

  /// a draft with its whole message (`full`) or just its headers.
  public func getDraft(id: String, full: Bool = true, priority: CallPriority = .visible)
    async throws -> GmailDraft
  {
    try await get(
      "/drafts/\(queryEncoded(id))?format=\(full ? "full" : "metadata")", priority: priority)
  }

  /// send a draft as it stands, tried once and not paced, as Android does.
  public func sendDraft(id: String) async throws -> GmailMessage {
    struct Body: Encodable { var id: String }
    let data = try await call("POST", "/drafts/send", json: encoded(Body(id: id)), paced: false)
    return try googleDecoder.decode(GmailMessage.self, from: data)
  }

  /// delete a draft for good.
  public func deleteDraft(id: String) async throws {
    _ = try await call("DELETE", "/drafts/\(queryEncoded(id))")
  }

  /// one page of drafts (ids with their message and thread ids).
  public func listDrafts(pageToken: String? = nil, priority: CallPriority = .visible)
    async throws -> GmailDraftList
  {
    var parameters = [("maxResults", "500")]
    if let pageToken { parameters.append(("pageToken", pageToken)) }
    return try await get("/drafts?\(queryString(parameters))", priority: priority)
  }
}
