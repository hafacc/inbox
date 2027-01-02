import InboxCore
import SwiftUI

/// the theme's named colors, the same tokens as web's CSS variables and Android's `PaperColors`.
struct Paper: Equatable {
  /// page background.
  var page: Color
  /// the menu drawer's background.
  var sidebar: Color
  /// card background.
  var card: Color
  /// menus and sheets above a card.
  var raised: Color
  /// muted fill: chips, tiles.
  var muted: Color
  /// a pressed row.
  var hover: Color
  /// search and text fields.
  var field: Color
  /// card borders.
  var border: Color
  /// stronger borders.
  var borderStrong: Color
  /// lines between rows inside a card.
  var separator: Color
  /// body text.
  var text: Color
  /// secondary text.
  var textSecondary: Color
  /// faint text and icons.
  var faint: Color
  /// the theme's color: compose, links, the current mailbox.
  var accent: Color
  /// the accent as text on cards.
  var accentStrong: Color
  /// text on the accent.
  var onAccent: Color
  /// a light fill of the accent.
  var accentSoft: Color
  /// the keyboard's focus on a row.
  var focus: Color
  /// snooze.
  var snooze: Color
  /// snooze's fill.
  var snoozeSoft: Color
  /// text on snooze's fill.
  var onSnoozeSoft: Color
  /// text on snooze.
  var onSnooze: Color
  /// done.
  var done: Color
  /// done's fill.
  var doneSoft: Color
  /// text on done.
  var onDone: Color
  /// delete and errors.
  var danger: Color
  /// text on danger.
  var onDanger: Color
  /// a light tint of the danger color, behind a delete swipe before it arms.
  var dangerSoft: Color
  /// the dim behind a menu.
  var scrim: Color
  /// encrypted mail's locks and the "Encrypted" label, as Android's (done's color).
  var lock: Color { done }
  /// the undo bar.
  var snackbar: Color
  /// text on the undo bar.
  var onSnackbar: Color
  /// the undo bar's button.
  var snackbarAccent: Color
  /// avatar fills and their initials' colors, picked by `avatarIndex`.
  var avatars: [AvatarColors]
  /// label colors by tone (`red`, `blue`, …).
  var labelTones: [String: Color]

  /// one avatar's fill and initials color.
  struct AvatarColors: Equatable {
    var fill: Color
    var ink: Color
  }

  /// the theme the colors are from.
  var themeId: ThemeId
  /// light or dark.
  var mode: ColorMode

  /// the paper colors of a theme in a mode.
  init(themeId: String, mode: ColorMode) {
    self.themeId = Themes.themeIdFrom(themeId)
    self.mode = mode
    let tokens = Themes.themeColors(self.themeId, mode: mode)
    func token(_ name: String) -> Color { Color(hex: tokens[name] ?? "#ff00ff") }
    page = token("bg")
    sidebar = token("sidebar")
    card = token("surface")
    raised = token("surface-raised")
    muted = token("surface-muted")
    hover = token("surface-hover")
    field = token("field")
    border = token("border")
    borderStrong = token("border-strong")
    separator = token("separator")
    text = token("text")
    textSecondary = token("text-secondary")
    faint = token("muted")
    accent = token("accent")
    accentStrong = token("accent-strong")
    onAccent = token("on-accent")
    accentSoft = token("accent-soft")
    focus = token("focus")
    snooze = token("snooze")
    snoozeSoft = token("snooze-soft")
    onSnoozeSoft = token("on-snooze-soft")
    onSnooze = token("on-snooze")
    done = token("done")
    doneSoft = token("done-soft")
    onDone = token("on-done")
    danger = token("danger")
    onDanger = token("on-danger")
    dangerSoft = token("danger-soft")
    scrim = token("scrim")
    snackbar = token("snackbar")
    onSnackbar = token("on-snackbar")
    snackbarAccent = token("snackbar-accent")
    avatars = (0..<Themes.avatarCount).map { index in
      AvatarColors(fill: token("avatar-\(index)"), ink: token("on-avatar-\(index)"))
    }
    var tones: [String: Color] = [:]
    for (name, hex) in tokens where name.hasPrefix("label-") {
      tones[String(name.dropFirst("label-".count))] = Color(hex: hex)
    }
    labelTones = tones
  }

  /// the colors of the avatar an address draws with.
  func avatar(for email: String) -> AvatarColors {
    avatars.isEmpty
      ? AvatarColors(fill: muted, ink: textSecondary)
      : avatars[Themes.avatarIndex(email, count: avatars.count)]
  }

  /// a label tone's color, gray for an unknown one.
  func tone(_ name: String) -> Color {
    labelTones[name] ?? labelTones["gray"] ?? faint
  }
}

extension Color {
  /// a color from `#rrggbb`.
  init(hex: String) {
    let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    let value = digits.count == 6 ? UInt32(digits, radix: 16) ?? 0xFF00FF : 0xFF00FF
    self.init(
      .sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
      blue: Double(value & 0xFF) / 255)
  }
}

extension EnvironmentValues {
  /// the current paper colors.
  @Entry var paper = Paper(themeId: "green", mode: .light)
  /// the tone of the label each todo tag names, by the tag's key; tags naming none are absent.
  @Entry var labelTagTones: [String: String] = [:]
}

/// the text styles of the app's recurring roles; other text uses a system text style directly.
enum AppFont {
  /// a screen title.
  static let title = Font.title3.weight(.semibold)
  /// a row's sender line.
  static let sender = Font.body
  /// a section heading.
  static let section = Font.subheadline.weight(.semibold)
}
