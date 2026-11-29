import FirebaseAuth
import Foundation

/// what the `signIn` function returns: Google's tokens from the code exchange and the account's
/// email.
struct SignInResult: Equatable {
  /// google id token, issued to the Web client.
  let idToken: String
  /// google access token from the same exchange.
  let accessToken: String
  /// google account email.
  let email: String

  /// read the callable's answer; throws when it lacks either token.
  init(callableData data: Any?) throws {
    let fields = data as? [String: Any]
    guard let idToken = fields?["idToken"] as? String, !idToken.isEmpty,
      let accessToken = fields?["accessToken"] as? String, !accessToken.isEmpty
    else {
      throw URLError(.badServerResponse)
    }
    self.idToken = idToken
    self.accessToken = accessToken
    email = fields?["email"] as? String ?? ""
  }

  /// the Firebase credential for Google's sign-in with these tokens.
  var credential: AuthCredential {
    GoogleAuthProvider.credential(withIDToken: idToken, accessToken: accessToken)
  }
}
