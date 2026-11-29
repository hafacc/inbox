import Foundation
import InboxCore

/// how labels show on this platform: categories' names, SF Symbols for the shared icon ids, and a
/// Gmail label with its stored settings (InboxCore's `LabelPrefsRules`).
enum LabelDisplay {
  /// the names shown for Gmail's bundled categories, as Android names them.
  static let categoryNames: [String: String] = [
    "CATEGORY_PROMOTIONS": "Promotions", "CATEGORY_SOCIAL": "Social",
    "CATEGORY_UPDATES": "Updates", "CATEGORY_FORUMS": "Forums",
  ]

  private static let symbols: [String: String] = [
    "tag": "tag", "users": "person.2", "bell": "bell", "message-square": "bubble.left",
    "info": "info.circle", "inbox": "tray", "star": "star", "heart": "heart",
    "briefcase": "briefcase", "home": "house", "receipt": "receipt", "shopping-bag": "bag",
    "credit-card": "creditcard", "landmark": "building.columns", "plane": "airplane",
    "car": "car", "truck": "truck.box", "package": "shippingbox", "calendar": "calendar",
    "book": "book", "graduation-cap": "graduationcap",
    "code": "chevron.left.forwardslash.chevron.right",
    "newspaper": "newspaper", "file-text": "doc.text", "folder": "folder", "music": "music.note",
    "camera": "camera", "gift": "gift", "utensils": "fork.knife", "coffee": "cup.and.saucer",
    "dumbbell": "dumbbell", "stethoscope": "stethoscope", "gamepad": "gamecontroller",
    "baby": "figure.and.child.holdinghands", "paw": "pawprint", "leaf": "leaf", "globe": "globe",
    "lock": "lock", "flag": "flag", "sparkles": "sparkles",
  ]

  /// the SF Symbol for a shared icon id (`shared/themes/label-icons.json`).
  static func symbol(_ icon: String) -> String? { symbols[icon] }

  /// the tone a label shows in: a category's fixed one, else Gmail's color folded to a tone.
  static func tone(_ label: MailLabel) -> String {
    (LabelPrefsRules.categoryTones[label.id] ?? Themes.labelTone(label.color)).rawValue
  }

  /// a Gmail label with its stored settings applied; nil for system labels other than the
  /// bundled categories.
  static func label(_ gmail: GmailLabel, prefs: JSONValue?) -> MailLabel? {
    let category = categoryNames[gmail.id]
    guard gmail.type != "system" || category != nil else { return nil }
    let label = MailLabel(
      id: gmail.id, name: category ?? gmail.name, isSystem: category != nil,
      color: gmail.color?.backgroundColor, sidebar: true, bundle: true, icon: nil,
      visibility: gmail.labelListVisibility)
    return applying(prefs, to: label)
  }

  /// a label with its stored settings (or their defaults) applied.
  static func applying(_ prefs: JSONValue?, to label: MailLabel) -> MailLabel {
    let settings = LabelPrefsRules.labelPrefsFrom(
      prefs, label: LabelBasis(id: label.id, labelListVisibility: label.visibility))
    var applied = label
    applied.sidebar = settings.sidebar
    applied.bundle = settings.bundle
    applied.icon = settings.icon
    return applied
  }
}
