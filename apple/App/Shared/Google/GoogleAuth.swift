import FirebaseAuth
import FirebaseCore
import FirebaseFunctions
import Foundation
import InboxCore

/// gmail access is gone (revoked, or the stored grant lost); the user has to sign in again.
struct ReauthNeeded: Error {}

/// the server has no refresh token for the account, so Google's consent screen must show again.
struct ConsentNeeded: Error {}

/// sign-in and the Gmail token plumbing, as Android's `AuthManager`.
///
/// Google's OAuth sign-in on the web (`GoogleOAuthRequest`) hands the app an authorization code
/// for every scope the app needs, issued to the Web client; the `signIn` function swaps it for a
/// refresh token it keeps, and returns Google's id and access tokens, which sign in to Firebase
/// through its Google provider. After that, `gmailToken` mints short-lived access tokens, cached in
/// `tokens`.
@MainActor
final class GoogleAuth {
  /// every scope the app asks for once, covering web, Android, iOS and the server.
  nonisolated static let scopes = [
    "openid", "email", "profile",
    "https://www.googleapis.com/auth/gmail.modify",
    "https://www.googleapis.com/auth/gmail.settings.basic",
    "https://www.googleapis.com/auth/contacts.readonly",
    "https://www.googleapis.com/auth/contacts.other.readonly",
    "https://www.googleapis.com/auth/calendar.events",
  ]

  private static let emailKey = "auth.email"
  private static let linkedKey = "auth.linked"

  /// runs when Gmail access ended, with the reason to show; it signs out
  /// (``signOut(uid:)``).
  var onReauth: ((String) -> Void)?
  // whether a sign-out is under way, from the first lost grant that asked for one.
  private var signingOut = false

  /// gmail access tokens from the `gmailToken` function.
  let tokens: TokenCache

  init() {
    // the app's model, and so this, is made before the app delegate's launch callback runs.
    Self.configureFirebase()
    let relay = ReauthRelay()
    tokens = TokenCache {
      do {
        let result = try await Functions.functions(region: FirebaseConfig.functionsRegion)
          .httpsCallable("gmailToken").call()
        let data = result.data as? [String: Any]
        guard let token = data?["accessToken"] as? String else {
          throw URLError(.badServerResponse)
        }
        let expiresAt = (data?["expiresAt"] as? NSNumber)?.int64Value ?? 0
        return AccessToken(token: token, expiresAt: expiresAt)
      } catch {
        if Self.isReauth(error) {
          relay.fire()
          throw ReauthNeeded()
        } else {
          throw error
        }
      }
    }
    relay.action = { [weak self] in
      Task { @MainActor in self?.reauth() }
    }
  }

  /// configure Firebase from `FirebaseConfig`, once; does nothing while its ids are placeholders.
  static func configureFirebase() {
    FirebaseConfig.configure()
  }

  /// whether a function call failed because Gmail access has to be granted again.
  nonisolated static func isReauth(_ error: Error) -> Bool {
    let error = error as NSError
    return error.domain == FunctionsErrorDomain
      && error.code == FunctionsErrorCode.failedPrecondition.rawValue
      && error.localizedDescription == "reauth"
  }

  /// the Firebase user's id, or nil when signed out.
  var uid: String? { Auth.auth().currentUser?.uid }

  /// whether the ID token of the user `uid` carries the custom claim `admin: true`, as it changes.
  ///
  /// it yields now and on each new token, as web's `onIdTokenChanged`, so a claim set later shows
  /// once the token refreshes; false while another user or none is signed in. A token that can't
  /// be read yields nothing, so the last value stands; the next token change reads it again.
  func adminUpdates(uid: String) -> AsyncStream<Bool> {
    AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
      let handle = Auth.auth().addIDTokenDidChangeListener { _, user in
        if let user, user.uid == uid {
          user.getIDTokenResult { result, _ in
            if let result { continuation.yield(result.claims["admin"] as? Bool == true) }
          }
        } else {
          continuation.yield(false)
        }
      }
      let box = ListenerHandle(handle)
      continuation.onTermination = { _ in
        Task { @MainActor in Auth.auth().removeIDTokenDidChangeListener(box.handle) }
      }
    }
  }

  /// call `action` with the Firebase user's id, nil when signed out, now and each time it
  /// changes, until ``stopWatchingUser(_:)`` with the handle returned.
  func watchUser(_ action: @escaping @MainActor @Sendable (String?) -> Void)
    -> AuthStateDidChangeListenerHandle
  {
    Auth.auth().addStateDidChangeListener { _, user in
      let uid = user?.uid
      Task { @MainActor in action(uid) }
    }
  }

  /// stop a ``watchUser(_:)``.
  func stopWatchingUser(_ handle: AuthStateDidChangeListenerHandle) {
    Auth.auth().removeStateDidChangeListener(handle)
  }

  /// the linked Gmail address.
  var email: String {
    Auth.auth().currentUser?.email ?? UserDefaults.standard.string(forKey: Self.emailKey) ?? ""
  }

  /// whether this device linked Gmail before, so Google needn't show the consent screen again.
  var linkedBefore: Bool { UserDefaults.standard.bool(forKey: Self.linkedKey) }

  /// trade an authorization code from ``GoogleOAuthRequest`` for a Firebase session through
  /// `signIn`; throws `ConsentNeeded` when the server has no refresh token for the account.
  func completeSignIn(code: String) async throws {
    let result: HTTPSCallableResult
    do {
      result = try await Functions.functions(region: FirebaseConfig.functionsRegion)
        .httpsCallable("signIn").call(
          ["code": code, "redirectUri": GoogleOAuthRequest.redirectURI])
    } catch {
      if Self.isReauth(error) { throw ConsentNeeded() } else { throw error }
    }
    let signedIn = try SignInResult(callableData: result.data)
    UserDefaults.standard.set(signedIn.email, forKey: Self.emailKey)
    UserDefaults.standard.set(true, forKey: Self.linkedKey)
    _ = try await Auth.auth().signIn(with: signedIn.credential)
  }

  /// take this phone off the push devices of `uid`, sign out of Firebase and forget the token.
  ///
  /// `uid` is the account as the sign-out began, so nothing here reaches an account signed in
  /// since.
  func signOut(uid: String) async {
    signingOut = true
    defer { signingOut = false }
    await PushDevices.shared.forget(uid: uid)
    await tokens.invalidate()
    UserDefaults.standard.removeObject(forKey: Self.emailKey)
    // the next sign-in shows Google's consent screen again, as Android's.
    UserDefaults.standard.removeObject(forKey: Self.linkedKey)
    if Auth.auth().currentUser?.uid == uid { try? Auth.auth().signOut() }
  }

  /// delete the account on the server (`deleteAccount`); ``signOut(uid:)`` follows.
  func deleteAccount() async throws {
    guard uid != nil else { return }
    let result = try await Functions.functions(region: FirebaseConfig.functionsRegion)
      .httpsCallable("deleteAccount").call()
    guard (result.data as? [String: Any])?["deleted"] as? Bool == true else {
      throw URLError(.badServerResponse)
    }
    await PushDevices.shared.release()
  }

  // a lost grant fails every token fetch under way; the first one signs out, as Android's
  // `if (signingOut) return`.
  private func reauth() {
    guard !signingOut, uid != nil else { return }
    signingOut = true
    onReauth?("Gmail access ended. Sign in again to reconnect.")
  }
}

/// carries the token cache's "Gmail access ended" to the auth object made after it.
final class ReauthRelay: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: (@Sendable () -> Void)?

  /// what a lost grant runs.
  var action: (@Sendable () -> Void)? {
    get { lock.withLock { stored } }
    set { lock.withLock { stored = newValue } }
  }

  /// run the action, if one is set.
  func fire() {
    action?()
  }
}

/// an ID-token listener's handle, passed to the main actor to remove it.
private final class ListenerHandle: @unchecked Sendable {
  /// the handle from `addIDTokenDidChangeListener`.
  let handle: IDTokenDidChangeListenerHandle

  init(_ handle: IDTokenDidChangeListenerHandle) {
    self.handle = handle
  }
}
