import UIKit

/// what holding the app's icon offers, as Android's `LauncherShortcut`.
///
/// New email and Search are declared in `Info-iOS.plist` so they are there from install, and New
/// todo is added while todos are on. A pick waits in `AppModel.quickAction` for the mail screen, across sign-in.
@MainActor
final class QuickActions {
  /// the one instance, which the app's scene delegate hands picks to.
  static let shared = QuickActions()

  private weak var app: AppModel?
  // a pick made before the app model was attached.
  private var early: QuickAction?

  /// hand picks to `app` from now on.
  func attach(_ app: AppModel) {
    self.app = app
    if let early {
      app.quickAction = early
      self.early = nil
    }
  }

  /// take the shortcut `item` the icon was held for; false when it isn't one of the app's.
  @discardableResult
  func perform(_ item: UIApplicationShortcutItem) -> Bool {
    guard let action = QuickAction(rawValue: item.type) else { return false }
    if let app {
      app.quickAction = action
    } else {
      early = action
    }
    return true
  }

  /// offer New todo while `todosOn`, and take it away while todos are off, as Android's
  /// `offerTodoShortcut`.
  func offer(todosOn: Bool) {
    UIApplication.shared.shortcutItems =
      todosOn
      ? [
        UIApplicationShortcutItem(
          type: QuickAction.newTodo.rawValue, localizedTitle: "New todo", localizedSubtitle: nil,
          icon: UIApplicationShortcutIcon(systemImageName: "checklist"))
      ] : []
  }
}

/// the app's window scene's delegate, only to take the icon's shortcuts.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
  /// take a shortcut picked while the app was running.
  func windowScene(
    _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    completionHandler(QuickActions.shared.perform(shortcutItem))
  }

  /// take the shortcut that launched the app, if any.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    if let item = connectionOptions.shortcutItem { QuickActions.shared.perform(item) }
  }
}
