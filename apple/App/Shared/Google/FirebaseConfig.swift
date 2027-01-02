import FirebaseAuth
import FirebaseCore
import Foundation

/// the public Firebase config for project `hafa-inbox`, as Android's `FirebaseConfig`.
///
/// access is enforced by the Firestore rules. The iOS app's own ids come from
/// `Config/Google.xcconfig` through the Info plist, and are `PLACEHOLDER_…` until the iOS apps are
/// made in the Firebase and Google Cloud consoles.
enum FirebaseConfig {
  /// project number, also the FCM sender id.
  static let projectNumber = "477521298784"
  /// firebase project id.
  static let projectID = "hafa-inbox"
  /// cloud Storage bucket.
  static let storageBucket = "hafa-inbox.firebasestorage.app"
  /// region the functions are deployed to.
  static let functionsRegion = "us-central1"
  /// the Google OAuth Web client id; the iOS sign-in asks Google for an authorization code issued
  /// to it.
  static let webClientID =
    "477521298784-3eti5o33bkp8es32qgrfks5qppf0qt33.apps.googleusercontent.com"

  private static func info(_ key: String) -> String {
    Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "PLACEHOLDER_MISSING"
  }

  /// the Firebase iOS app id, `1:<project number>:ios:<hash>`.
  static var applicationID: String { info("InboxFirebaseAppID") }
  /// the Firebase iOS API key.
  static var apiKey: String { info("InboxFirebaseAPIKey") }
  /// the Google OAuth iOS client id.
  static var iOSClientID: String { info("InboxGoogleClientID") }

  /// the Keychain group the app shares with its notification extension, `<team>.cc.hafa.inbox`:
  /// the unlocked private key and the Firebase sign-in live there.
  static var keychainGroup: String { info("InboxKeychainGroup") }

  /// whether any of the iOS ids still holds a placeholder.
  static var hasPlaceholders: Bool {
    [applicationID, apiKey, iOSClientID].contains { $0.hasPrefix("PLACEHOLDER") }
  }

  /// configure Firebase from these ids, once, with the sign-in kept in ``keychainGroup`` so the
  /// notification extension shares it; does nothing while the ids are placeholders.
  static func configure() {
    guard !hasPlaceholders, FirebaseApp.app() == nil else { return }
    let options = FirebaseOptions(googleAppID: applicationID, gcmSenderID: projectNumber)
    options.apiKey = apiKey
    options.projectID = projectID
    options.storageBucket = storageBucket
    options.clientID = iOSClientID
    FirebaseApp.configure(options: options)
    try? Auth.auth().useUserAccessGroup(keychainGroup)
  }
}
