import Foundation
import Testing

@testable import InboxCore

/// a transport that answers from a list and records what it was sent.
final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var answers: [HTTPResponse]
  private(set) var requests: [URLRequest] = []

  init(_ answers: [HTTPResponse]) {
    self.answers = answers
  }

  func send(_ request: URLRequest) async throws -> HTTPResponse {
    lock.withLock {
      requests.append(request)
      return answers.isEmpty
        ? HTTPResponse(status: 200, body: Data("{}".utf8)) : answers.removeFirst()
    }
  }
}

/// tokens numbered by fetch, counting invalidations.
actor CountingTokens: TokenSource {
  private(set) var fetched = 0
  private(set) var invalidated = 0
  private var current: String?

  func token() async throws -> String {
    if let current {
      return current
    } else {
      fetched += 1
      let token = "token-\(fetched)"
      current = token
      return token
    }
  }

  func invalidate(token: String) async {
    invalidated += 1
    if current == token { current = nil }
  }
}

private func json(_ text: String, status: Int = 200) -> HTTPResponse {
  HTTPResponse(status: status, body: Data(text.utf8))
}

@Test func listThreadsBuildsTheQuery() async throws {
  let transport = ScriptedTransport([json(#"{"threads":[{"id":"t1","snippet":"hi"}]}"#)])
  let client = GmailClient(tokens: CountingTokens(), transport: transport)
  let page = try await client.listThreads(
    ThreadListOptions(labelIds: ["INBOX", "STARRED"], query: "from:a b", maxResults: 20))
  #expect(page.threads?.map(\.id) == ["t1"])
  let url = try #require(transport.requests.first?.url?.absoluteString)
  #expect(
    url == "https://gmail.googleapis.com/gmail/v1/users/me/threads?labelIds=INBOX&labelIds=STARRED"
      + "&q=from%3Aa%20b&maxResults=20")
  #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
}

@Test func unauthorizedRetriesOnceWithAFreshToken() async throws {
  let tokens = CountingTokens()
  let transport = ScriptedTransport([
    json("{}", status: 401), json(#"{"emailAddress":"someone@example.com","historyId":"7"}"#),
  ])
  let profile = try await GmailClient(tokens: tokens, transport: transport).getProfile()
  #expect(profile.emailAddress == "someone@example.com")
  #expect(await tokens.invalidated == 1)
  #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer token-2")
}

@Test func errorsCarryGooglesReason() async throws {
  let body =
    #"{"error":{"code":403,"message":"Slow down","errors":[{"reason":"userRateLimitExceeded"}]}}"#
  let transport = ScriptedTransport(
    Array(
      repeating: HTTPResponse(status: 403, body: Data(body.utf8), retryAfter: " 12 "),
      count: GmailPace.readRetries + 1))
  let clock = Clock()
  let pacer = GmailPacer(now: { clock.now }, sleep: { clock.now += $0 }, jitter: { 0 })
  let client = GmailClient(tokens: CountingTokens(), transport: transport, pacer: pacer)
  await #expect(
    throws: GoogleAPIError(
      status: 403, message: "Slow down", reason: "userRateLimitExceeded", retryAfterSeconds: 12)
  ) {
    try await client.listLabels()
  }
  #expect(transport.requests.count == GmailPace.readRetries + 1)
  #expect(clock.now == 4 * 12_000)
}

@Test func sendDraftIsTriedOnceAfterAUsageLimit() async throws {
  let transport = ScriptedTransport([json("{}", status: 429), json(#"{"id":"m1"}"#)])
  let client = GmailClient(tokens: CountingTokens(), transport: transport)
  await #expect(throws: GoogleAPIError.self) { try await client.sendDraft(id: "d1") }
  #expect(transport.requests.count == 1)
  #expect(await client.pacer.pausedUntil == 0)
}

@Test func modifyThreadSendsTheLabelChange() async throws {
  let transport = ScriptedTransport([json("{}")])
  try await GmailClient(tokens: CountingTokens(), transport: transport)
    .modifyThread(id: "t/1", add: ["STARRED"], remove: ["INBOX"])
  let request = try #require(transport.requests.first)
  #expect(request.httpMethod == "POST")
  #expect(request.url?.path().hasSuffix("/threads/t%2F1/modify") == true)
  let sent = try #require(JSONValue.parse(request.httpBody ?? Data()))
  #expect(
    sent
      == .object([
        "addLabelIds": .array([.string("STARRED")]), "removeLabelIds": .array([.string("INBOX")]),
      ]))
}

@Test func createDraftUploadsTheMessage() async throws {
  let transport = ScriptedTransport([json(#"{"id":"d1","message":{"id":"m1","threadId":"t1"}}"#)])
  let draft = try await GmailClient(tokens: CountingTokens(), transport: transport)
    .createDraft(mime: "Subject: Hi\r\n\r\nHello", threadId: "t1")
  #expect(draft.id == "d1")
  let request = try #require(transport.requests.first)
  #expect(request.url?.absoluteString.hasPrefix("https://gmail.googleapis.com/upload/") == true)
  let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
  #expect(body.contains(#"{"message":{"threadId":"t1"}}"#))
  #expect(body.contains("Subject: Hi\r\n\r\nHello"))
}

@Test func threadsDecodeWithMissingFields() throws {
  let text = """
    {"id":"t1","messages":[{"id":"m1","internalDate":"1700000000000","labelIds":["INBOX"],
    "payload":{"mimeType":"text/plain","headers":[{"name":"subject","value":"Hello"}],
    "body":{"data":"SGk","size":2}}}],"extra":true}
    """
  let thread = try JSONDecoder().decode(GmailThread.self, from: Data(text.utf8))
  let message = try #require(thread.messages?.first)
  #expect(message.receivedAt == 1_700_000_000_000)
  #expect(message.payload?.header("Subject") == "Hello")
  #expect(message.threadId == nil)
}

@Test func tokenCacheSharesOneFetchUntilNearExpiry() async throws {
  let clock = Clock()
  let fetches = Counter()
  let cache = TokenCache(
    clock: { clock.now },
    fetch: {
      let count = await fetches.next()
      return AccessToken(token: "t\(count)", expiresAt: 100_000)
    })
  #expect(try await cache.token() == "t1")
  #expect(try await cache.token() == "t1")
  clock.now = 100_000 - TokenCache.marginMs
  #expect(try await cache.token() == "t2")
  await cache.invalidate()
  clock.now = 0
  #expect(try await cache.token() == "t3")
  await cache.invalidate(token: "t2")
  #expect(try await cache.token() == "t3")
  await cache.invalidate(token: "t3")
  #expect(try await cache.token() == "t4")
}

/// a settable clock for the token cache.
final class Clock: @unchecked Sendable {
  var now: Int64 = 0
}

/// counts calls.
actor Counter {
  private var count = 0

  func next() -> Int {
    count += 1
    return count
  }
}

@Test func getMessageRecipientsReadsOnlyTheAnswersHeaders() async throws {
  let transport = ScriptedTransport([json(#"{"id":"m1"}"#)])
  let client = GmailClient(tokens: CountingTokens(), transport: transport)
  let message = try await client.getMessageRecipients(id: "m1")
  #expect(message.id == "m1")
  let url = try #require(transport.requests.first?.url?.absoluteString)
  #expect(
    url
      == "https://gmail.googleapis.com/gmail/v1/users/me/messages/m1?format=metadata"
      + "&metadataHeaders=From&metadataHeaders=Reply-To&metadataHeaders=To&metadataHeaders=Cc"
      + "&fields=id%2Cpayload%28headers%29")
}
