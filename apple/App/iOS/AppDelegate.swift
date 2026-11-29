import FirebaseCore
import FirebaseMessaging
import InboxCore
import UIKit

/// sets Firebase up at launch, hands APNs' device token to Firebase Messaging, and passes the
/// pushes the app gets itself to `PushCenter`, gives the window scene the delegate that takes the
/// icon's shortcuts, and starts WebKit early (`HTMLBody.warmUp`).
final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    GoogleAuth.configureFirebase()
    PushCenter.shared.configure()
    SnoozeReminderCenter.shared.registerRefresh()
    SavedMailRefresh.shared.registerRefresh()
    ChangeFlush.shared.registerTask()
    Task {
      // once the first screen is up; WebKit's start blocks the main thread for a moment.
      try? await Task.sleep(for: .milliseconds(500))
      guard application.applicationState != .background else { return }
      HTMLBody.warmUp()
      // loads the HTML parser too, which the first email's page waits on.
      _ = await Task.detached(priority: .utility) { Compose.splitQuotedHtml("<p></p>") }.value
    }
    if FirebaseApp.app() != nil {
      application.registerForRemoteNotifications()
    }
    return true
  }

  func application(
    _ application: UIApplication, configurationForConnecting session: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
    configuration.delegateClass = QuickActionSceneDelegate.self
    return configuration
  }

  func application(
    _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    Messaging.messaging().apnsToken = deviceToken
  }

  func application(
    _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
  ) async -> UIBackgroundFetchResult {
    if FirebaseApp.app() != nil { Messaging.messaging().appDidReceiveMessage(userInfo) }
    let push = PushData(userInfo)
    // an alert push on screen goes through `willPresent` instead, which refreshes.
    let alert = (userInfo["aps"] as? [String: Any])?["alert"] != nil
    let onScreen = application.applicationState == .active
    if push.kind == "message" && alert && onScreen { return .noData }
    if push.kind == "snooze" {
      await SnoozeReminderCenter.shared.check()
      return .newData
    }
    await PushCenter.shared.received(push, onScreen: onScreen)
    return .newData
  }
}
