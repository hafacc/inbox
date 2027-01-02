import Foundation

/// where the app keeps its shown theme and light-or-dark choice: the App Group's defaults, so the
/// share extension draws in them too.
enum SharedLook {
  /// the App Group's defaults, else the app's own.
  static var defaults: UserDefaults { UserDefaults(suiteName: ShareInbox.appGroup) ?? .standard }
  /// the shown theme's id.
  static let themeKey = "colorTheme"
  /// the light-or-dark choice: `system`, `light` or `dark`.
  static let appearanceKey = "appearance"
}
