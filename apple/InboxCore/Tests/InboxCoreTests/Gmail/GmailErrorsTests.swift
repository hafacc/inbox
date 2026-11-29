import Foundation
import Testing

@testable import InboxCore

// android's GmailClientTest cases for `isRetryable`, and `errorText`'s wording.
@Suite struct GmailErrorsTests {
  @Test func retryableErrors() {
    let limited = GoogleAPIError(
      status: 403, message: "Slow down", reason: "userRateLimitExceeded")
    #expect(GmailErrors.isRateLimited(limited))
    #expect(GmailErrors.isRetryable(limited))
    let refused = GoogleAPIError(status: 403, message: "Nope", reason: "insufficientPermissions")
    #expect(!GmailErrors.isRetryable(refused))
    #expect(GmailErrors.isRetryable(GoogleAPIError(status: 429, message: "slow down")))
    #expect(GmailErrors.isRetryable(GoogleAPIError(status: 503, message: "busy")))
    #expect(GmailErrors.isRetryable(URLError(.notConnectedToInternet)))
    #expect(GmailErrors.isRetryable(URLError(.timedOut)))
  }

  @Test func aTimeoutIsNotOffline() {
    #expect(!GmailErrors.isNetworkError(URLError(.timedOut)))
    #expect(GmailErrors.isTimeout(URLError(.timedOut)))
    #expect(GmailErrors.isNetworkError(NSError(domain: NSURLErrorDomain, code: -1009)))
  }

  // android's `isNetworkError`: any `IOException` but a socket timeout.
  @Test func anyNetworkFailureButATimeoutIsOffline() {
    for code: URLError.Code in [
      .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
      .dnsLookupFailed, .secureConnectionFailed, .badServerResponse, .cannotParseResponse,
      .resourceUnavailable, .serverCertificateUntrusted,
    ] {
      #expect(GmailErrors.isNetworkError(URLError(code)), "\(code)")
    }
    for code: URLError.Code in [.timedOut, .cancelled, .badURL, .unsupportedURL] {
      #expect(!GmailErrors.isNetworkError(URLError(code)), "\(code)")
    }
    #expect(!GmailErrors.isNetworkError(CancellationError()))
    #expect(!GmailErrors.isNetworkError(GoogleAPIError(status: 503, message: "busy")))
    #expect(GmailErrors.isRetryable(URLError(.badServerResponse)))
  }

  @Test func onlyGmailRefusingDropsAChange() {
    #expect(GmailErrors.retryLater(CancellationError()))
    #expect(GmailErrors.retryLater(GoogleAPIError(status: 500, message: "busy")))
    #expect(!GmailErrors.retryLater(GoogleAPIError(status: 404, message: "Not Found")))
    #expect(!GmailErrors.retryLater(GoogleAPIError(status: 400, message: "Invalid label")))
  }

  @Test func errorTexts() {
    func text(_ error: Error, pausedUntil: Int64 = 0) -> String {
      GmailErrors.errorText(error, pausedUntil: pausedUntil, now: 10_000)
    }
    let limited = GoogleAPIError(status: 429, message: "Quota")
    #expect(text(URLError(.notConnectedToInternet)) == "You're offline.")
    #expect(text(URLError(.timedOut)) == "Gmail didn't answer in time.")
    #expect(
      text(limited, pausedUntil: 12_001) == "Gmail asked us to slow down. Trying again in 3 s.")
    #expect(
      text(limited, pausedUntil: 10_000) == "Gmail asked us to slow down. Trying again shortly.")
    #expect(text(GoogleAPIError(status: 400, message: "Bad label")) == "Gmail said: Bad label")
    #expect(text(CancellationError()) == "Something went wrong.")
    #expect(
      GmailErrors.errorText(CancellationError(), pausedUntil: 0, now: 0, offline: { _ in true })
        == "You're offline.")
  }
}
