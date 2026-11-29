// which failed Gmail calls wait to be tried again, and what a list or thread that failed says.
// Ported from Android's `isRetryable` (core GmailClient.kt), `retryLater` (Sending.kt) and
// `errorText` (MailState.kt); runs Android's GmailClientTest cases.

import Foundation

/// how the apps read a failed Gmail call.
public enum GmailErrors {
  // URL errors that aren't the network failing, as Android's `isNetworkError` takes every
  // `IOException` but a socket timeout: a timeout is a slow link, not offline; a canceled call
  // was cut off by its caller; a bad URL is a mistake in the call.
  private static let notNetworkCodes: Set<URLError.Code> = [
    .timedOut, .cancelled, .badURL, .unsupportedURL,
  ]

  private static func urlCode(_ error: Error) -> URLError.Code? {
    if let error = error as? URLError {
      return error.code
    } else {
      let error = error as NSError
      return error.domain == NSURLErrorDomain ? URLError.Code(rawValue: error.code) : nil
    }
  }

  /// whether an error means the network failed rather than that Gmail refused: any URL error,
  /// as Android takes any `IOException`, but a timeout (a slow link, not offline), a call
  /// canceled by its caller, or a bad URL.
  public static func isNetworkError(_ error: Error) -> Bool {
    urlCode(error).map { !notNetworkCodes.contains($0) } ?? false
  }

  /// whether a call got no answer within its time.
  public static func isTimeout(_ error: Error) -> Bool {
    urlCode(error) == .timedOut
  }

  /// whether a Google API error is a usage limit, which passes if the call is tried again later.
  public static func isRateLimited(_ error: Error) -> Bool {
    if let error = error as? GoogleAPIError {
      return GmailPace.isUsageLimit(status: error.status, reason: error.reason)
    } else {
      return false
    }
  }

  /// whether a failed call may go through later: offline, a usage limit, no answer in time, or a
  /// Google server error.
  public static func isRetryable(_ error: Error) -> Bool {
    isNetworkError(error) || isRateLimited(error) || isTimeout(error)
      || ((error as? GoogleAPIError).map { $0.status >= 500 } ?? false)
  }

  /// whether a failed Gmail call waits to be tried again.
  ///
  /// a usage limit, a Google error, or no Gmail answer at all. Only Gmail refusing it otherwise
  /// drops it.
  public static func retryLater(_ error: Error) -> Bool {
    !(error is GoogleAPIError) || isRetryable(error)
  }

  /// what a list, its next page or a thread that failed to load says, `pausedUntil` being when
  /// Gmail's usage-limit pause ends and `now` the time, both epoch milliseconds; `offline` says
  /// whether the error means the device is offline.
  public static func errorText(
    _ error: Error, pausedUntil: Int64, now: Int64,
    offline: (Error) -> Bool = isNetworkError
  ) -> String {
    let seconds = (pausedUntil - now + 999) / 1000
    if offline(error) {
      return "You're offline."
    } else if isTimeout(error) {
      return "Gmail didn't answer in time."
    } else if isRateLimited(error) && seconds > 0 {
      return "Gmail asked us to slow down. Trying again in \(seconds) s."
    } else if isRateLimited(error) {
      return "Gmail asked us to slow down. Trying again shortly."
    } else if let error = error as? GoogleAPIError {
      return "Gmail said: \(error.message)"
    } else {
      return "Something went wrong."
    }
  }
}
