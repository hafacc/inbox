import Foundation

/// a Google access token and when it stops working.
public struct AccessToken: Sendable, Hashable {
  /// the token.
  public var token: String
  /// when it stops working, epoch milliseconds.
  public var expiresAt: Int64

  /// a token that stops working at `expiresAt`.
  public init(token: String, expiresAt: Int64) {
    self.token = token
    self.expiresAt = expiresAt
  }
}

/// where access tokens come from, and how to drop one Google refused.
public protocol TokenSource: Sendable {
  /// a token good for the next call.
  func token() async throws -> String
  /// forget `token`, which Google refused, unless a newer one has already replaced it.
  func invalidate(token: String) async
}

/// keeps one access token until shortly before it expires, sharing a single fetch between callers,
/// as Android's `TokenCache` does.
public actor TokenCache: TokenSource {
  /// how long before expiry a cached token is replaced, in milliseconds.
  public static let marginMs: Int64 = 60_000

  private let fetch: @Sendable () async throws -> AccessToken
  private let clock: @Sendable () -> Int64
  private var current: AccessToken?
  private var pending: Task<AccessToken, Error>?

  /// a cache that gets tokens from `fetch`, reading the time from `clock` (epoch milliseconds).
  public init(
    clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
    fetch: @escaping @Sendable () async throws -> AccessToken
  ) {
    self.fetch = fetch
    self.clock = clock
  }

  /// the cached token while it is fresh, else a new one.
  public func token() async throws -> String {
    if let current, current.expiresAt - Self.marginMs > clock() {
      return current.token
    } else if let pending {
      return try await pending.value.token
    } else {
      let task = Task { try await fetch() }
      pending = task
      defer { pending = nil }
      let fetched = try await task.value
      current = fetched
      return fetched.token
    }
  }

  /// forget the cached token, so the next call fetches one.
  public func invalidate() {
    current = nil
  }

  /// forget the cached token if it is still `token`; calls that sent an older one leave a newer
  /// one alone.
  public func invalidate(token: String) {
    if current?.token == token { current = nil }
  }
}
