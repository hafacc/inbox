import Foundation

/// a color: sRGB channels 0–255 and alpha 0–1 (`Rgba` of `shared/src/dark-mail.ts`).
public struct Rgba: Sendable, Hashable {
  /// red channel, 0–255.
  public let red: Double
  /// green channel, 0–255.
  public let green: Double
  /// blue channel, 0–255.
  public let blue: Double
  /// opacity, 0–1.
  public let alpha: Double

  /// make a color from its channels and opacity.
  public init(red: Double, green: Double, blue: Double, alpha: Double) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }
}

/// the colors dark mail is drawn toward: the page behind it, and text and links it leaves unset
/// (`DarkPalette` of `shared/src/dark-mail.ts`).
public struct DarkPalette: Sendable, Hashable {
  /// what the mail sits on.
  public let page: Rgba
  /// text color for text the mail leaves unset; also the lightest text the mail's own turns into.
  public let text: Rgba
  /// link color for links the mail leaves unset.
  public let link: Rgba

  /// make a palette from its page, text and link colors.
  public init(page: Rgba, text: Rgba, link: Rgba) {
    self.page = page
    self.text = text
    self.link = link
  }
}

/// light or dark.
public enum ColorMode: String, Sendable, Hashable, Codable, CaseIterable {
  /// light colors.
  case light
  /// dark colors.
  case dark
}

/// a color theme's id, as stored in `users/{uid}.settings.theme`.
public enum ThemeId: String, Sendable, Hashable, Codable, CaseIterable {
  /// fern.
  case green
  /// the blue theme.
  case blue
  /// the plum theme.
  case plum
  /// the clay theme.
  case clay
  /// the slate theme.
  case slate
}

/// a Gmail label color folded into a theme.
public enum LabelTone: String, Sendable, Hashable, Codable, CaseIterable {
  /// red.
  case red
  /// orange.
  case orange
  /// yellow.
  case yellow
  /// green.
  case green
  /// teal.
  case teal
  /// blue.
  case blue
  /// purple.
  case purple
  /// pink.
  case pink
  /// gray.
  case gray
}

/// a color theme as the settings list it.
public struct ThemeInfo: Sendable, Hashable {
  /// stored id.
  public let id: ThemeId
  /// name shown.
  public let name: String

  /// make a theme entry from its id and name.
  public init(id: ThemeId, name: String) {
    self.id = id
    self.name = name
  }
}

/// `shared/themes/themes.json`.
struct ThemesData: Sendable, Hashable, Decodable {
  let defaultTheme: String
  let neutral: [String: [String: String]]
  let themes: [ThemeData]
  let avatars: [String: [[String]]]
  let email: EmailColorsData
  let labelTones: LabelTonesData

  enum CodingKeys: String, CodingKey {
    case defaultTheme = "default"
    case neutral, themes, avatars, email, labelTones
  }
}

/// one theme of `shared/themes/themes.json`.
struct ThemeData: Sendable, Hashable, Decodable {
  let id: String
  let name: String
  let emailLink: [String: String]
  let light: [String: String]
  let dark: [String: String]

  func colors(_ mode: ColorMode) -> [String: String] {
    mode == .light ? light : dark
  }
}

/// the message body colors of `shared/themes/themes.json`.
struct EmailColorsData: Sendable, Hashable, Decodable {
  let dim: String
  let light: [String: String]
  let dark: [String: String]

  func colors(_ mode: ColorMode) -> [String: String] {
    mode == .light ? light : dark
  }
}

/// the label tones of `shared/themes/themes.json`.
struct LabelTonesData: Sendable, Hashable, Decodable {
  let order: [String]
  let light: [String: String]
  let dark: [String: String]

  func colors(_ mode: ColorMode) -> [String: String] {
    mode == .light ? light : dark
  }
}

/// the color themes in `shared/themes/themes.json`, the same file web and Android read
/// (`shared/src/themes.ts`).
public enum Themes {
  private static let palette = GeneratedThemes.palette

  /// the theme used until one is chosen.
  public static let defaultTheme = ThemeId(rawValue: palette.defaultTheme) ?? .green

  /// every theme, in the order the picker shows them.
  public static let themes: [ThemeInfo] = palette.themes.compactMap { theme in
    ThemeId(rawValue: theme.id).map { id in ThemeInfo(id: id, name: theme.name) }
  }

  /// a short hash of the palette, so a copy of its colors saved elsewhere can tell it is out of
  /// date.
  public static let paletteVersion = GeneratedThemes.paletteVersion

  /// how many avatar color pairs a theme has.
  public static let avatarCount = palette.avatars[ColorMode.light.rawValue]?.count ?? 0

  /// a stored theme id, or the default when it is missing or unknown.
  public static func themeIdFrom(_ value: String?) -> ThemeId {
    value.flatMap(ThemeId.init(rawValue:)) ?? defaultTheme
  }

  private static func theme(_ id: ThemeId) -> ThemeData {
    palette.themes.first { theme in theme.id == id.rawValue }
      ?? palette.themes.first { theme in theme.id == defaultTheme.rawValue }!
  }

  /// every color of a theme in a mode, by token name (`bg`, `accent`, `avatar-0`, `label-red`, …).
  public static func themeColors(_ id: ThemeId, mode: ColorMode) -> [String: String] {
    var colors = palette.neutral[mode.rawValue] ?? [:]
    colors.merge(theme(id).colors(mode)) { _, themed in themed }
    for (index, pair) in (palette.avatars[mode.rawValue] ?? []).enumerated() {
      colors["avatar-\(index)"] = pair.first
      colors["on-avatar-\(index)"] = pair.last
    }
    let tones = palette.labelTones.colors(mode)
    for tone in palette.labelTones.order {
      colors["label-\(tone)"] = tones[tone]
    }
    return colors
  }

  /// the colors of a message body as CSS for its document.
  ///
  /// the page, and text, link and quote colors for whatever the mail leaves unset. Light draws the
  /// mail as sent on white. Dark goes with mail whose own colors ``darkPalette(_:)`` and the
  /// dark-mail rules have turned dark, and dims pictures a little.
  public static func emailStyle(_ id: ThemeId, mode: ColorMode) -> String {
    let email = palette.email
    let colors = email.colors(mode)
    let link = theme(id).emailLink[mode.rawValue] ?? ""
    let base =
      "html{background:\(colors["background"] ?? "")}body{color:\(colors["text"] ?? "")}"
      + "a{color:\(link)}blockquote{border-left-color:\(colors["quote"] ?? "")}"
    return mode == .light ? base : "\(base)img,video{filter:\(email.dim)}"
  }

  /// the colors dark mail is turned toward for a theme: its page, unset text and unset links.
  public static func darkPalette(_ id: ThemeId) -> DarkPalette {
    let dark = palette.email.dark
    func color(_ hex: String?) -> Rgba {
      let channels = hex.flatMap(hexChannels) ?? (0, 0, 0)
      return Rgba(
        red: Double(channels.red), green: Double(channels.green), blue: Double(channels.blue),
        alpha: 1)
    }
    return DarkPalette(
      page: color(dark["background"]), text: color(dark["text"]),
      link: color(theme(id).emailLink[ColorMode.dark.rawValue]))
  }

  private static func hexChannels(_ hex: String) -> (red: Int, green: Int, blue: Int)? {
    var digits = Substring(JavaScriptText.trim(hex))
    if digits.hasPrefix("#") { digits = digits.dropFirst() }
    guard digits.utf8.count == 6,
      digits.utf8.allSatisfy({ byte in
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
          || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte | 0x20)
      }),
      let value = Int(digits, radix: 16)
    else { return nil }
    return ((value >> 16) & 255, (value >> 8) & 255, value & 255)
  }

  /// the theme tone a Gmail label color folds into: by hue, or gray when it is nearly gray.
  public static func labelTone(_ hex: String?) -> LabelTone {
    guard let hex, !hex.isEmpty, let channels = hexChannels(hex) else { return .gray }
    let red = Double(channels.red) / 255
    let green = Double(channels.green) / 255
    let blue = Double(channels.blue) / 255
    let maximum = max(red, green, blue)
    let minimum = min(red, green, blue)
    let lightness = (maximum + minimum) / 2
    let chroma = maximum - minimum
    let saturation = chroma == 0 ? 0 : chroma / (1 - abs(2 * lightness - 1))
    guard saturation >= 0.15 else { return .gray }
    var hue: Double
    if maximum == red {
      hue = ((green - blue) / chroma).truncatingRemainder(dividingBy: 6)
    } else if maximum == green {
      hue = (blue - red) / chroma + 2
    } else {
      hue = (red - green) / chroma + 4
    }
    hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
    let limits: [(Double, LabelTone)] = [
      (15, .red), (40, .orange), (70, .yellow), (160, .green), (195, .teal), (255, .blue),
      (290, .purple), (345, .pink),
    ]
    return limits.first { limit, _ in hue < limit }?.1 ?? .red
  }

  /// which avatar color pair an address gets: stable, the same on every device.
  public static func avatarIndex(_ email: String, count: Int = avatarCount) -> Int {
    var hash: UInt64 = 0
    for scalar in email.lowercased().unicodeScalars {
      hash = (hash * 31 + UInt64(scalar.value)) & 0xFFFF_FFFF
    }
    return Int(hash % UInt64(count))
  }

  private static func luminance(_ hex: String) -> Double {
    guard let channels = hexChannels(hex) else { preconditionFailure("not a color: \(hex)") }
    func linear(_ channel: Int) -> Double {
      let value = Double(channel) / 255
      return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(channels.red) + 0.7152 * linear(channels.green) + 0.0722
      * linear(channels.blue)
  }

  /// the WCAG contrast ratio between two `#rrggbb` colors.
  public static func contrastRatio(_ first: String, _ second: String) -> Double {
    let lighter = max(luminance(first), luminance(second))
    let darker = min(luminance(first), luminance(second))
    return (lighter + 0.05) / (darker + 0.05)
  }
}
