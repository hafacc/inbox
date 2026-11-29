import Foundation

/// an HTTP response: status, body and the `Retry-After` header.
public struct HTTPResponse: Sendable {
  /// HTTP status.
  public var status: Int
  /// response body.
  public var body: Data
  /// the `Retry-After` header, when sent.
  public var retryAfter: String?

  /// a response with these parts.
  public init(status: Int, body: Data, retryAfter: String? = nil) {
    self.status = status
    self.body = body
    self.retryAfter = retryAfter
  }
}

/// the HTTP the Google clients need; throws `URLError` when the network is unreachable.
public protocol HTTPTransport: Sendable {
  /// send one request.
  func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// `HTTPTransport` over a `URLSession`.
public struct URLSessionTransport: HTTPTransport {
  private let session: URLSession

  /// a transport over `session`.
  public init(session: URLSession = .shared) {
    self.session = session
  }

  /// send one request through the session.
  public func send(_ request: URLRequest) async throws -> HTTPResponse {
    let (data, response) = try await session.data(for: request)
    let http = response as? HTTPURLResponse
    return HTTPResponse(
      status: http?.statusCode ?? 0, body: data,
      retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
  }
}

/// a Google API call that came back with an error status, with Google's reason when it gave one.
public struct GoogleAPIError: Error, Sendable, Equatable {
  /// HTTP status.
  public var status: Int
  /// google's message, or `HTTP <status>`.
  public var message: String
  /// google's reason (`userRateLimitExceeded`, `notFound`…), when it gave one.
  public var reason: String?
  /// seconds Google asked to wait, when it gave them.
  public var retryAfterSeconds: Int?

  /// an error with these parts.
  public init(status: Int, message: String, reason: String? = nil, retryAfterSeconds: Int? = nil) {
    self.status = status
    self.message = message
    self.reason = reason
    self.retryAfterSeconds = retryAfterSeconds
  }

  /// whether what the call named doesn't exist.
  public var isNotFound: Bool { status == 404 }

  /// whether the call may go through if tried again later: a usage limit or a server error.
  public var isRetryable: Bool {
    status == 429 || status >= 500
      || (status == 403
        && ["rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded"].contains(reason ?? ""))
  }
}

/// percent-encodes a query value the way Google's APIs expect (spaces as `%20`).
func queryEncoded(_ value: String) -> String {
  var allowed = CharacterSet.alphanumerics
  allowed.insert(charactersIn: "-._~")
  return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

/// `name=value` pairs joined with `&`, each part encoded.
func queryString(_ parameters: [(String, String)]) -> String {
  parameters.map { "\(queryEncoded($0.0))=\(queryEncoded($0.1))" }.joined(separator: "&")
}

/// the JSON decoder for Google's answers.
let googleDecoder = JSONDecoder()

/// one authorized call to a Google REST API with the user's token: retries once with a fresh token
/// on 401 and turns an error status into `GoogleAPIError`.
func googleRequest(
  tokens: any TokenSource, transport: any HTTPTransport, method: String, url: String,
  body: Data? = nil, contentType: String = "application/json", retried: Bool = false
) async throws -> Data {
  guard let address = URL(string: url) else { throw URLError(.badURL) }
  var request = URLRequest(url: address, timeoutInterval: 30)
  request.httpMethod = method
  let token = try await tokens.token()
  request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
  if let body {
    request.httpBody = body
    request.setValue(contentType, forHTTPHeaderField: "Content-Type")
  }
  let response = try await transport.send(request)
  if response.status == 401 && !retried {
    await tokens.invalidate(token: token)
    return try await googleRequest(
      tokens: tokens, transport: transport, method: method, url: url, body: body,
      contentType: contentType, retried: true)
  } else if !(200...299).contains(response.status) {
    let detail = (try? googleDecoder.decode(GoogleErrorBody.self, from: response.body))?.error
    let reason =
      detail?.errors?.lazy.compactMap(\.reason).first
      ?? detail?.details?.lazy.compactMap(\.reason).first
    throw GoogleAPIError(
      status: response.status, message: detail?.message ?? "HTTP \(response.status)",
      reason: reason,
      retryAfterSeconds: response.retryAfter.flatMap {
        Int($0.trimmingCharacters(in: .whitespaces))
      })
  } else {
    return response.body
  }
}
