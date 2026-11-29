import Foundation
import Testing

@testable import Inbox

/// reading the `signIn` function's answer into Firebase's Google sign-in.
@Suite struct SignInResultTests {
  @Test func readsTheTokensAndEmail() throws {
    let result = try SignInResult(callableData: [
      "idToken": "id", "accessToken": "access", "email": "someone@example.com",
    ])
    #expect(result.idToken == "id")
    #expect(result.accessToken == "access")
    #expect(result.email == "someone@example.com")
    #expect(result.credential.provider == "google.com")
  }

  @Test func refusesAnAnswerWithoutBothTokens() {
    #expect(throws: URLError.self) { try SignInResult(callableData: ["customToken": "old"]) }
    #expect(throws: URLError.self) { try SignInResult(callableData: ["idToken": "id"]) }
    #expect(throws: URLError.self) { try SignInResult(callableData: nil) }
  }
}
