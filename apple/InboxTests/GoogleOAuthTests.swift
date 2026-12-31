import AuthenticationServices
import Foundation
import Testing

@testable import Inbox

/// google's OAuth web sign-in: the authorization URL, reading the redirect back, and when the
/// consent screen is asked for, as Android's sign-in.
@MainActor
@Suite struct GoogleOAuthTests {
  private let request = GoogleOAuthRequest(
    clientID: "web-client.apps.googleusercontent.com", scopes: GoogleAuth.scopes, consent: false,
    state: "state-1")

  private func query(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
  }

  private func callback(_ query: String) throws -> URL {
    try #require(URL(string: "https://inbox.hafa.cc/oauth/ios?\(query)"))
  }

  @Test func urlAsksForAnOfflineCodeForEveryScope() throws {
    let url = request.url
    #expect(url.absoluteString.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth?"))
    let fields = query(url)
    #expect(fields["client_id"] == "web-client.apps.googleusercontent.com")
    #expect(fields["redirect_uri"] == "https://inbox.hafa.cc/oauth/ios")
    #expect(fields["response_type"] == "code")
    #expect(fields["access_type"] == "offline")
    #expect(fields["state"] == "state-1")
    #expect(fields["scope"]?.split(separator: " ").map(String.init) == GoogleAuth.scopes)
    #expect(fields["scope"]?.contains("https://www.googleapis.com/auth/gmail.modify") == true)
    #expect(fields["prompt"] == nil)
    // the Web client is confidential: the server exchanges the code with its secret, no PKCE.
    #expect(fields["code_challenge"] == nil)
    // spaces and slashes in the scopes are encoded, not left raw.
    #expect(!url.absoluteString.contains(" "))
  }

  @Test func consentAddsThePrompt() {
    var consenting = request
    consenting.consent = true
    #expect(query(consenting.url)["prompt"] == "consent")
  }

  @Test func signInRequestUsesTheWebClientAndAFreshState() {
    let first = GoogleOAuthRequest.signIn(consent: true)
    let second = GoogleOAuthRequest.signIn(consent: false)
    #expect(first.clientID == FirebaseConfig.webClientID)
    #expect(first.consent && !second.consent)
    #expect(first.state != second.state)
    #expect(first.state.count >= 43)
    #expect(first.state.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
  }

  @Test func callbackGivesTheCode() throws {
    #expect(try request.code(from: callback("state=state-1&code=4/0abc&scope=email")) == "4/0abc")
  }

  @Test func callbackWithAnotherStateIsRefused() throws {
    #expect(throws: GoogleOAuthError.stateMismatch) {
      try request.code(from: callback("state=other&code=4/0abc"))
    }
    #expect(throws: GoogleOAuthError.stateMismatch) {
      try request.code(from: callback("code=4/0abc"))
    }
  }

  @Test func callbackErrors() throws {
    #expect(throws: CancellationError.self) {
      try request.code(from: callback("state=state-1&error=access_denied"))
    }
    #expect(throws: GoogleOAuthError.denied("invalid_scope")) {
      try request.code(from: callback("state=state-1&error=invalid_scope"))
    }
    #expect(throws: GoogleOAuthError.noCode) {
      try request.code(from: callback("state=state-1"))
    }
    #expect(throws: GoogleOAuthError.wrongCallback) {
      try request.code(
        from: #require(URL(string: "https://example.com/oauth/ios?state=state-1&code=x")))
    }
  }

  @Test func closingTheSheetCancels() throws {
    #expect(throws: CancellationError.self) {
      try request.code(
        from: nil, error: ASWebAuthenticationSessionError(.canceledLogin))
    }
    #expect(throws: URLError.self) {
      try request.code(from: nil, error: URLError(.notConnectedToInternet))
    }
    #expect(throws: GoogleOAuthError.noCode) { try request.code(from: nil, error: nil) }
    #expect(try request.code(from: callback("state=state-1&code=c"), error: nil) == "c")
  }

  // runs one sign-in with the server answering `ConsentNeeded` to the codes in `refused`;
  // returns the consent argument of each Google prompt and whether it signed in.
  private func signIn(linkedBefore: Bool, refused: Set<String>) async -> ([Bool], Bool) {
    var prompts: [Bool] = []
    var count = 0
    do {
      try await SignInConsent.run(
        linkedBefore: linkedBefore,
        authorize: { consent in
          prompts.append(consent)
          count += 1
          return "code-\(count)"
        },
        complete: { code in if refused.contains(code) { throw ConsentNeeded() } })
      return (prompts, true)
    } catch {
      return (prompts, false)
    }
  }

  @Test func firstSignInOnADeviceAsksForConsent() async {
    let (prompts, signedIn) = await signIn(linkedBefore: false, refused: [])
    #expect(prompts == [true])
    #expect(signedIn)
  }

  @Test func linkedDeviceLetsGoogleDecide() async {
    let (prompts, signedIn) = await signIn(linkedBefore: true, refused: [])
    #expect(prompts == [false])
    #expect(signedIn)
  }

  @Test func noRefreshTokenAsksOnceMoreWithConsent() async {
    let (prompts, signedIn) = await signIn(linkedBefore: true, refused: ["code-1"])
    #expect(prompts == [false, true])
    #expect(signedIn)
  }

  @Test func noRefreshTokenAfterConsentFails() async {
    let (prompts, signedIn) = await signIn(linkedBefore: false, refused: ["code-1"])
    #expect(prompts == [true])
    #expect(!signedIn)
    let (again, retried) = await signIn(linkedBefore: true, refused: ["code-1", "code-2"])
    #expect(again == [false, true])
    #expect(!retried)
  }

  @Test func cancelingTheFirstPromptDoesNotRetry() async {
    var prompts: [Bool] = []
    await #expect(throws: CancellationError.self) {
      try await SignInConsent.run(
        linkedBefore: true,
        authorize: { consent in
          prompts.append(consent)
          throw CancellationError()
        },
        complete: { _ in })
    }
    #expect(prompts == [false])
  }
}
