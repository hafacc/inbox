import AuthenticationServices
import CryptoKit
import Foundation
import InboxCore

/// why a passkey step didn't give a secret.
enum PasskeyProblem: Sendable {
  /// the user closed the prompt.
  case canceled
  /// the passkey provider can't do the PRF extension.
  case noPrf
  /// no passkey for the mail is on this device.
  case noneFound
  /// this provider already holds a passkey for the mail.
  case alreadyHere
  /// anything else.
  case failed
}

/// a passkey step that didn't give a secret.
struct PasskeyError: Error {
  /// why.
  var problem: PasskeyProblem
}

/// a passkey just made: its id, its PRF salt and the secret they give.
struct CreatedPasskey: Sendable {
  /// credential id, base64url.
  var credentialId: String
  /// PRF salt, base64url.
  var salt: String
  /// the 32-byte PRF output.
  var secret: [UInt8]
}

/// a passkey just used: which one, and the secret its salt gave.
struct AssertedPasskey: Sendable {
  /// credential id, base64url.
  var credentialId: String
  /// the 32-byte PRF output.
  var secret: [UInt8]
}

/// WebAuthn passkeys with the PRF extension for relying party `inbox.hafa.cc`
/// (docs/pgp-contract.md "Passkeys"), through AuthenticationServices: iCloud Keychain on the device
/// gives the same PRF output for a passkey and salt as a browser does.
@MainActor
enum Passkeys {
  /// the relying party every client shares.
  static let relyingParty = "inbox.hafa.cc"

  private static var provider: ASAuthorizationPlatformPublicKeyCredentialProvider {
    ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
  }

  /// make a passkey for the account (`uid`, shown as `name`), evaluating PRF with a new salt;
  /// `existing` are credential ids already listed, which the provider won't make again.
  static func create(uid: String, name: String, displayName: String, existing: [String])
    async throws -> CreatedPasskey
  {
    let salt = Pgp.randomBytes(32)
    let request = provider.createCredentialRegistrationRequest(
      challenge: Data(Pgp.randomBytes(32)), name: name, userID: Data(uid.utf8))
    request.displayName = displayName
    request.userVerificationPreference = .required
    request.excludedCredentials = existing.compactMap(credentialData).map {
      ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
    }
    request.prf = .inputValues(.init(saltInput1: Data(salt)))
    let authorization = try await perform(request)
    guard
      let credential = authorization.credential
        as? ASAuthorizationPlatformPublicKeyCredentialRegistration
    else { throw PasskeyError(problem: .failed) }
    guard let prf = credential.prf, prf.isSupported else { throw PasskeyError(problem: .noPrf) }
    let credentialId = Pgp.toBase64Url([UInt8](credential.credentialID))
    if let first = prf.first {
      return CreatedPasskey(
        credentialId: credentialId, salt: Pgp.toBase64Url(salt), secret: bytes(first))
    }
    // some providers turn PRF on at creation without evaluating it; one assertion gives it.
    let asserted = try await assert([credentialId: Pgp.toBase64Url(salt)])
    return CreatedPasskey(
      credentialId: credentialId, salt: Pgp.toBase64Url(salt), secret: asserted.secret)
  }

  /// use one of the listed passkeys (credential id to salt, both base64url) and evaluate PRF with
  /// its salt.
  static func assert(_ salts: [String: String]) async throws -> AssertedPasskey {
    let request = provider.createCredentialAssertionRequest(challenge: Data(Pgp.randomBytes(32)))
    request.userVerificationPreference = .required
    var perCredential: [Data: ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues] = [:]
    for (credentialId, salt) in salts {
      guard let id = credentialData(credentialId), let saltData = credentialData(salt) else {
        continue
      }
      perCredential[id] = .init(saltInput1: saltData)
    }
    request.allowedCredentials = perCredential.keys.map {
      ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
    }
    request.prf = .perCredentialInputValues(perCredential)
    let authorization = try await perform(request)
    guard
      let credential = authorization.credential
        as? ASAuthorizationPlatformPublicKeyCredentialAssertion
    else { throw PasskeyError(problem: .failed) }
    guard let prf = credential.prf else { throw PasskeyError(problem: .noPrf) }
    return AssertedPasskey(
      credentialId: Pgp.toBase64Url([UInt8](credential.credentialID)), secret: bytes(prf.first))
  }

  /// a credential id or salt as stored (base64url, or base64 from older clients) as bytes.
  static func credentialData(_ text: String) -> Data? {
    var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
    return Data(base64Encoded: standard)
  }

  /// a stored credential id in the form an assertion reports it, for matching.
  static func normalizedId(_ text: String) -> String? {
    credentialData(text).map { Pgp.toBase64Url([UInt8]($0)) }
  }

  private static func bytes(_ key: SymmetricKey) -> [UInt8] {
    key.withUnsafeBytes { [UInt8]($0) }
  }

  private static func perform(_ request: ASAuthorizationRequest) async throws -> ASAuthorization {
    let delegate = PasskeyDelegate()
    let controller = ASAuthorizationController(authorizationRequests: [request])
    controller.delegate = delegate
    controller.presentationContextProvider = delegate
    return try await withCheckedThrowingContinuation { continuation in
      delegate.continuation = continuation
      controller.performRequests()
      // the controller holds its delegate weakly; this keeps it until the prompt ends.
      delegate.keepAlive = controller
    }
  }
}

/// hands an authorization controller's answer to the waiting call.
private final class PasskeyDelegate: NSObject, ASAuthorizationControllerDelegate,
  ASAuthorizationControllerPresentationContextProviding
{
  var continuation: CheckedContinuation<ASAuthorization, Error>?
  var keepAlive: ASAuthorizationController?
  private var selfReference: PasskeyDelegate?

  override init() {
    super.init()
    selfReference = self
  }

  private func finish(_ result: Result<ASAuthorization, Error>) {
    continuation?.resume(with: result)
    continuation = nil
    keepAlive = nil
    selfReference = nil
  }

  func authorizationController(
    controller: ASAuthorizationController,
    didCompleteWithAuthorization authorization: ASAuthorization
  ) {
    finish(.success(authorization))
  }

  func authorizationController(
    controller: ASAuthorizationController, didCompleteWithError error: Error
  ) {
    let problem: PasskeyProblem
    switch (error as? ASAuthorizationError)?.code {
    case .canceled: problem = .canceled
    case .matchedExcludedCredential: problem = .alreadyHere
    case .notInteractive, .failed: problem = .noneFound
    default: problem = .failed
    }
    finish(.failure(PasskeyError(problem: problem)))
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    #if os(iOS)
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
        return window
      } else if let scene = scenes.first {
        return ASPresentationAnchor(windowScene: scene)
      } else {
        preconditionFailure("a passkey prompt needs a window")
      }
    #else
      return ASPresentationAnchor()
    #endif
  }
}
