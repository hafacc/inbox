import Foundation
import Testing

@testable import InboxCore

@Suite struct ThemeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("theme-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let section = try #require(cases[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  private func themeAndMode(_ testCase: JSONValue) throws -> (ThemeId, ColorMode) {
    // an unknown id ("nope") is what themeIdFrom turns into the default.
    let theme = Themes.themeIdFrom(testCase["theme"]?.stringValue)
    let mode = try #require(testCase["mode"]?.stringValue.flatMap(ColorMode.init(rawValue:)))
    return (theme, mode)
  }

  @Test func labelTone() throws {
    for testCase in try section("labelTone") {
      let hex = testCase["hex"]?.stringValue
      #expect(
        Themes.labelTone(hex).rawValue == testCase["tone"]?.stringValue,
        Comment(rawValue: hex ?? "null"))
    }
  }

  @Test func avatarIndex() throws {
    for testCase in try section("avatarIndex") {
      let email = try #require(testCase["email"]?.stringValue)
      let count = try #require(testCase["count"]?.intValue)
      #expect(
        Themes.avatarIndex(email, count: count) == testCase["index"]?.intValue,
        Comment(rawValue: email))
    }
  }

  @Test func colors() throws {
    for testCase in try section("colors") {
      let (theme, mode) = try themeAndMode(testCase)
      let colors = Themes.themeColors(theme, mode: mode)
      for (token, value) in try #require(testCase["expect"]?.objectValue) {
        #expect(colors[token] == value.stringValue, "\(theme) \(mode) \(token)")
      }
    }
  }

  @Test func emailStyle() throws {
    for testCase in try section("emailStyle") {
      let (theme, mode) = try themeAndMode(testCase)
      #expect(
        Themes.emailStyle(theme, mode: mode) == testCase["css"]?.stringValue, "\(theme) \(mode)")
    }
  }

  private func color(in css: String, after prefix: String) throws -> String {
    let range = try #require(css.range(of: prefix))
    return String(css[range.upperBound...].prefix(7))
  }

  @Test func darkMailReadsOnItsPageAndTheApps() throws {
    for theme in Themes.themes {
      let css = Themes.emailStyle(theme.id, mode: .dark)
      let colors = Themes.themeColors(theme.id, mode: .dark)
      let text = try color(in: css, after: "body{color:")
      let link = try color(in: css, after: "a{color:")
      let grounds = [
        try color(in: css, after: "html{background:"), try #require(colors["surface"]),
        try #require(colors["bg"]),
      ]
      for ground in grounds {
        #expect(Themes.contrastRatio(text, ground) >= 7, "\(theme.id) text on \(ground)")
        #expect(Themes.contrastRatio(link, ground) >= 4.5, "\(theme.id) link on \(ground)")
      }
      let lightLink = try color(in: Themes.emailStyle(theme.id, mode: .light), after: "a{color:")
      #expect(Themes.contrastRatio(lightLink, "#ffffff") >= 4.5, "\(theme.id) light link")
    }
  }

  @Test func contrast() throws {
    let pairs: [(String, String, Double)] = [
      ("text", "bg", 7), ("text", "surface", 7), ("text", "sidebar", 7),
      ("text-secondary", "surface", 4.5), ("text-secondary", "bg", 4.5), ("muted", "surface", 4.5),
      ("on-accent", "accent", 4.5), ("accent-strong", "surface", 4.5),
      ("accent-strong", "accent-soft", 4.5), ("accent", "surface", 3), ("focus", "surface", 3),
      ("focus", "bg", 3), ("on-done", "done", 4.5), ("done", "done-soft", 3),
      ("on-snooze-soft", "snooze-soft", 4.5), ("on-danger", "danger", 4.5),
      ("danger", "surface", 4.5), ("on-snackbar", "snackbar", 7),
      ("snackbar-accent", "snackbar", 4.5),
    ]
    for theme in Themes.themes {
      for mode in ColorMode.allCases {
        let colors = Themes.themeColors(theme.id, mode: mode)
        for (foreground, background, minimum) in pairs {
          let ratio = Themes.contrastRatio(
            try #require(colors[foreground]), try #require(colors[background]))
          #expect(ratio >= minimum, "\(theme.id) \(mode) \(foreground) on \(background)")
        }
        for index in 0..<6 {
          let ratio = Themes.contrastRatio(
            try #require(colors["on-avatar-\(index)"]), try #require(colors["avatar-\(index)"]))
          #expect(ratio >= 4.5, "\(theme.id) \(mode) avatar \(index)")
        }
        for tone in LabelTone.allCases {
          let ratio = Themes.contrastRatio(
            try #require(colors["label-\(tone.rawValue)"]), try #require(colors["surface"]))
          #expect(ratio >= 3, "\(theme.id) \(mode) label \(tone)")
        }
      }
    }
  }

  @Test func unknownThemesFallBackToGreen() {
    #expect(Themes.themeIdFrom("plum") == .plum)
    #expect(Themes.themeIdFrom("neon") == .green)
    #expect(Themes.themeIdFrom(nil) == .green)
  }

  @Test func darkPaletteIsTheDarkMailColors() {
    let palette = Themes.darkPalette(.green)
    #expect(palette.page == Rgba(red: 0x20, green: 0x1E, blue: 0x1B, alpha: 1))
    #expect(palette.text == Rgba(red: 0xEE, green: 0xEA, blue: 0xE2, alpha: 1))
    #expect(palette.link == Rgba(red: 0xA3, green: 0xD8, blue: 0xBC, alpha: 1))
  }
}
