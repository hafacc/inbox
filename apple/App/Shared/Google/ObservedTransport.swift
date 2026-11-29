import FirebaseFunctions
import Foundation
import InboxCore

/// whether an error means a call got no answer from the server.
enum ConnectionErrors {
  private static let unansweredCodes: Set<URLError.Code> = [
    .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
    .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
    .callIsActive, .secureConnectionFailed,
  ]

  /// whether `error` is the network failing (a URL error saying so, or Functions' `unavailable`)
  /// rather than the server refusing.
  static func isOffline(_ error: Error) -> Bool {
    if let error = error as? URLError {
      return unansweredCodes.contains(error.code)
    }
    let error = error as NSError
    if error.domain == NSURLErrorDomain {
      return unansweredCodes.contains(URLError.Code(rawValue: error.code))
    } else {
      return error.domain == FunctionsErrorDomain
        && error.code == FunctionsErrorCode.unavailable.rawValue
    }
  }

  /// whether `error` means the device is offline, as a list's error says: the network failing
  /// (not a timeout, which is a slow link) or Functions' `unavailable`.
  static func isUnreachable(_ error: Error) -> Bool {
    let error = error as NSError
    return GmailErrors.isNetworkError(error)
      || (error.domain == FunctionsErrorDomain
        && error.code == FunctionsErrorCode.unavailable.rawValue)
  }

  /// what a failed call says of the connection: given up after its time limit, unanswered, or
  /// nil when the server answered.
  static func event(_ error: Error) -> ConnectionEvent? {
    if (error as? URLError)?.code == .timedOut {
      return .timedOut
    } else {
      return isOffline(error) ? .unanswered : nil
    }
  }
}

/// an `HTTPTransport` that tells `report` each call's outcome, as Android's `GmailClient` tells
/// `noteConnection`.
struct ObservedTransport: HTTPTransport {
  private let inner: any HTTPTransport
  private let report: @Sendable (ConnectionEvent) -> Void

  /// a transport over `inner` reporting to `report`.
  init(
    _ inner: any HTTPTransport = URLSessionTransport(),
    report: @escaping @Sendable (ConnectionEvent) -> Void
  ) {
    self.inner = inner
    self.report = report
  }

  /// send one request, reporting whether it was answered.
  func send(_ request: URLRequest) async throws -> HTTPResponse {
    do {
      let response = try await inner.send(request)
      report(.answered(status: response.status))
      return response
    } catch {
      if let event = ConnectionErrors.event(error) { report(event) }
      throw error
    }
  }
}

/// where a transport's reports go once the backend that made it is ready to take them.
@MainActor
final class ConnectionRelay {
  /// takes each report.
  var handler: (@MainActor (ConnectionEvent) -> Void)?

  /// a report function for `ObservedTransport`, passing each event on the main actor.
  nonisolated func reporter() -> @Sendable (ConnectionEvent) -> Void {
    { [weak self] event in Task { @MainActor in self?.handler?(event) } }
  }
}
