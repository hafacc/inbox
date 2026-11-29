import Foundation

/// an icon a label or bundle can show in place of its colored circle.
public struct LabelIcon: Sendable, Hashable, Codable {
  /// stored id.
  public let id: String
  /// name shown in the picker.
  public let name: String
  /// the lucide icon web draws.
  public let lucide: String
  /// the Material Icons Outlined icon Android draws.
  public let material: String

  /// make an icon from its id, name and the icons each app draws.
  public init(id: String, name: String, lucide: String, material: String) {
    self.id = id
    self.name = name
    self.lucide = lucide
    self.material = material
  }
}

/// gmail's Primary category in `shared/themes/label-icons.json`.
struct PrimaryCategoryData: Sendable, Hashable, Decodable {
  let id: String
  let icon: String
  let tone: String
}

/// `shared/themes/label-icons.json`.
struct LabelIconsData: Sendable, Hashable, Decodable {
  let icons: [LabelIcon]
  let categories: [String: String]
  let categoryTones: [String: String]
  let primary: PrimaryCategoryData
}

/// one label's settings, `users/{uid}/labelPrefs/{labelId}`, with defaults filled in.
public struct LabelPrefs: Sendable, Hashable, Codable {
  /// listed in the sidebar.
  public let sidebar: Bool
  /// folded into inbox bundles.
  public let bundle: Bool
  /// icon id, or nil for the colored circle.
  public let icon: String?

  /// make settings from their fields.
  public init(sidebar: Bool, bundle: Bool, icon: String?) {
    self.sidebar = sidebar
    self.bundle = bundle
    self.icon = icon
  }
}

/// the parts of a Gmail label its defaults come from.
public struct LabelBasis: Sendable, Hashable, Codable {
  /// label id.
  public let id: String
  /// gmail's own "show in label list" choice.
  public let labelListVisibility: String?

  /// make a basis from a label id and Gmail's label list choice.
  public init(id: String, labelListVisibility: String? = nil) {
    self.id = id
    self.labelListVisibility = labelListVisibility
  }
}

/// label icons and settings (`shared/src/label-prefs.ts`).
public enum LabelPrefsRules {
  /// every icon the picker offers, in picker order.
  public static let labelIcons = GeneratedLabelIcons.data.icons

  private static let iconIds = Set(labelIcons.map(\.id))

  /// the icon each Gmail category starts with.
  public static let categoryIcons = GeneratedLabelIcons.data.categories

  /// the label colors offered, by theme tone, each a text and background pair from Gmail's label
  /// palette (the API refuses other colors); the same choices as web's and Android's.
  public static let labelSwatches: [(tone: LabelTone, color: LabelColorInput)] = [
    (.red, LabelColorInput(textColor: "#ffffff", backgroundColor: "#fb4c2f")),
    (.orange, LabelColorInput(textColor: "#ffffff", backgroundColor: "#ffad47")),
    (.yellow, LabelColorInput(textColor: "#000000", backgroundColor: "#fad165")),
    (.green, LabelColorInput(textColor: "#ffffff", backgroundColor: "#16a766")),
    (.teal, LabelColorInput(textColor: "#ffffff", backgroundColor: "#2da2bb")),
    (.blue, LabelColorInput(textColor: "#ffffff", backgroundColor: "#4a86e8")),
    (.purple, LabelColorInput(textColor: "#ffffff", backgroundColor: "#a479e2")),
    (.pink, LabelColorInput(textColor: "#ffffff", backgroundColor: "#f691b3")),
    (.gray, LabelColorInput(textColor: "#ffffff", backgroundColor: "#999999")),
  ]

  /// stored in place of an icon id to show the colored circle instead.
  public static let noIcon = "none"

  /// the fixed color tone of each Gmail category, which Gmail doesn't let anyone color.
  public static let categoryTones: [String: LabelTone] = GeneratedLabelIcons.data.categoryTones
    .compactMapValues(LabelTone.init(rawValue:))

  /// whether a label is one of Gmail's categories, whose name, color and icon are fixed.
  public static func isCategory(_ labelId: String) -> Bool {
    categoryIcons[labelId] != nil
  }

  /// a label's settings from its stored doc (anything, possibly missing), with defaults for the
  /// rest; a category's icon is fixed.
  public static func labelPrefsFrom(_ stored: JSONValue?, label: LabelBasis) -> LabelPrefs {
    let doc: JSONValue? =
      switch stored {
      case .object, .array: stored
      default: nil
      }
    let icon = doc?["icon"]?.stringValue
    let categoryIcon = categoryIcons[label.id]
    return LabelPrefs(
      sidebar: doc?["sidebar"]?.boolValue ?? (label.labelListVisibility != "labelHide"),
      bundle: doc?["bundle"]?.boolValue ?? true,
      icon: categoryIcon ?? icon.flatMap { value in iconIds.contains(value) ? value : nil })
  }
}
