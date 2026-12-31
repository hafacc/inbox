import AuthenticationServices
import Foundation
import SwiftUI

/// google's OAuth sign-in on the web, in the system's sign-in browser sheet: the authorization
/// request for an offline code issued to the Web client, and reading Google's redirect back.
///
/// The code is issued to the Web client because the `signIn` function exchanges it with that
/// client's id and secret, and keeps the refresh token for it. Google sends the browser to
/// ``redirectURI``, an https page on the web app's domain that the sheet catches before it loads
/// (the app's `webcredentials` associated domain lets it). With `consent`, the request sets
/// `prompt=consent`, so Google shows its consent screen, which is when it hands out a refresh
/// token; otherwise Google decides, as Android's `AuthorizationRequest` without a prompt.
struct GoogleOAuthRequest: Equatable, Sendable {
  /// google's authorization endpoint.
  static let endpoint = "https://accounts.google.com/o/oauth2/v2/auth"
  /// the host of the page Google redirects to.
  static let callbackHost = "inbox.hafa.cc"
  /// the path of the page Google redirects to.
  static let callbackPath = "/oauth/ios"
  /// the redirect URI the code is issued for, which the server's exchange repeats.
  static let redirectURI = "https://\(callbackHost)\(callbackPath)"

  /// the OAuth client the code is issued to.
  var clientID: String
  /// the scopes asked for.
  var scopes: [String]
  /// whether Google must show its consent screen.
  var consent: Bool
  /// a random value Google echoes back, so a redirect this request didn't start is refused.
  var state: String

  /// a request for the app's scopes, issued to the Web client, with a fresh `state`.
  static func signIn(consent: Bool) -> GoogleOAuthRequest {
    GoogleOAuthRequest(
      clientID: FirebaseConfig.webClientID, scopes: GoogleAuth.scopes, consent: consent,
      state: randomState())
  }

  /// the URL that opens Google's sign-in.
  var url: URL {
    var components = URLComponents(string: Self.endpoint)!
    components.queryItems =
      [
        URLQueryItem(name: "client_id", value: clientID),
        URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
        URLQueryItem(name: "response_type", value: "code"),
        URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
        URLQueryItem(name: "access_type", value: "offline"),
        URLQueryItem(name: "state", value: state),
      ] + (consent ? [URLQueryItem(name: "prompt", value: "consent")] : [])
    return components.url!
  }

  /// the authorization code in Google's redirect.
  ///
  /// throws `CancellationError` when the user declined, as closing the sheet does, and
  /// ``GoogleOAuthError`` for anything else wrong.
  func code(from callback: URL) throws -> String {
    let components = URLComponents(url: callback, resolvingAgainstBaseURL: false)
    guard components?.scheme == "https", components?.host == Self.callbackHost,
      components?.path == Self.callbackPath
    else { throw GoogleOAuthError.wrongCallback }
    let items = components?.queryItems ?? []
    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
    guard value("state") == state else { throw GoogleOAuthError.stateMismatch }
    if let error = value("error") {
      if error == "access_denied" {
        throw CancellationError()
      } else {
        throw GoogleOAuthError.denied(error)
      }
    }
    guard let code = value("code"), !code.isEmpty else { throw GoogleOAuthError.noCode }
    return code
  }

  /// what the sign-in sheet ended with: the code, or `CancellationError` when the user closed it.
  func code(from callback: URL?, error: Error?) throws -> String {
    if let error {
      let sessionError = error as? ASWebAuthenticationSessionError
      if sessionError?.code == .canceledLogin { throw CancellationError() } else { throw error }
    } else if let callback {
      return try code(from: callback)
    } else {
      throw GoogleOAuthError.noCode
    }
  }

  // 32 random bytes, base64url.
  private static func randomState() -> String {
    var generator = SystemRandomNumberGenerator()
    let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    return Data(bytes).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}

/// why Google's redirect gave no code.
enum GoogleOAuthError: Error, Equatable {
  /// google answered with an error other than the user declining.
  case denied(String)
  /// the redirect's `state` isn't the request's.
  case stateMismatch
  /// the redirect carries no code.
  case noCode
  /// the redirect isn't to ``GoogleOAuthRequest/redirectURI``.
  case wrongCallback
}

/// the order of Google prompts in one sign-in, as Android's `SignInScreen`: the consent screen
/// first on a device that never linked Gmail, else Google's own choice; and when the server got
/// no refresh token (`ConsentNeeded`), once more with the consent screen, unless it was just shown.
@MainActor
enum SignInConsent {
  /// get a code from `authorize` (whose argument forces the consent screen) and hand it to
  /// `complete`, asking again with consent when `complete` throws `ConsentNeeded` and consent
  /// wasn't asked for already.
  static func run(
    linkedBefore: Bool, authorize: (_ consent: Bool) async throws -> String,
    complete: (_ code: String) async throws -> Void
  ) async throws {
    let consentFirst = !linkedBefore
    do {
      try await complete(try await authorize(consentFirst))
    } catch is ConsentNeeded where !consentFirst {
      try await complete(try await authorize(true))
    }
  }
}

/// the SwiftUI sign-in sheet for Google's OAuth request.
extension WebAuthenticationSession {
  /// show Google's sign-in and return the authorization code.
  ///
  /// `consent` forces Google's consent screen. Throws `CancellationError` when the user closes the
  /// sheet or declines.
  func googleCode(consent: Bool) async throws -> String {
    let request = GoogleOAuthRequest.signIn(consent: consent)
    let callback: URL
    do {
      callback = try await authenticate(
        using: request.url,
        callback: .https(
          host: GoogleOAuthRequest.callbackHost, path: GoogleOAuthRequest.callbackPath),
        preferredBrowserSession: .shared, additionalHeaderFields: [:])
    } catch {
      return try request.code(from: nil, error: error)
    }
    return try request.code(from: callback)
  }
}
