import Foundation
import SwiftSoup
import Testing

@testable import InboxCore

@Suite struct DarkMailFixtureTests {
  let cases: JSONValue
  let palette: DarkPalette

  init() throws {
    cases = try fixture("dark-mail-fixtures.json")
    let colors = try #require(cases["palette"])
    palette = DarkPalette(
      page: Self.color(colors["page"]), text: Self.color(colors["text"]),
      link: Self.color(colors["link"]))
  }

  private static func color(_ value: JSONValue?) -> Rgba {
    let channels = (value?.arrayValue ?? []).compactMap(\.doubleValue)
    return Rgba(
      red: channels[0], green: channels[1], blue: channels[2],
      alpha: channels.count > 3 ? channels[3] : 1)
  }

  private static func numbers(_ css: String) -> [Double] {
    if css.hasPrefix("#") {
      let digits = Array(css.dropFirst())
      return [0, 2, 4].map { start in
        Double(Int(String(digits[start..<start + 2]), radix: 16) ?? -1)
      }
    } else {
      return css.dropFirst(5).dropLast().split(separator: ",").map { part in
        Double(part.trimmingCharacters(in: .whitespaces)) ?? -1
      }
    }
  }

  /// whether a color is within 1 per channel (and 0.001 of alpha) of the fixture's.
  private static func near(_ actual: String?, _ expected: String) -> Bool {
    guard let actual else { return false }
    if actual == expected { return true }
    let have = numbers(actual)
    let want = numbers(expected)
    return have.count == want.count
      && zip(have, want).enumerated().allSatisfy { index, pair in
        abs(pair.0 - pair.1) <= (index < 3 ? 1 : 0.001)
      }
  }

  @Test func parsing() throws {
    for testCase in try fixtureCases(cases, "parsing") {
      let input = try #require(testCase["input"]?.stringValue)
      let parsed: Rgba? =
        switch testCase["kind"]?.stringValue {
        case "hex": DarkMail.hexColor(input)
        case "named": DarkMail.namedColor(input)
        case "attribute": DarkMail.attributeColor(input)
        default:
          DarkMail.functionColor(
            input, try readingDecode(testCase["args"], as: [ColorArgument].self))
        }
      #expect(parsed.map(DarkMail.cssColor) == testCase["expect"]?.stringValue, "\(input)")
    }
  }

  @Test func turned() throws {
    for testCase in try fixtureCases(cases, "turned") {
      let role = try readingDecode(testCase["role"], as: ColorRole.self)
      let expected = try #require(testCase["expect"]?.stringValue)
      let turned = DarkMail.darkColor(Self.color(testCase["color"]), role, palette)
      #expect(Self.near(DarkMail.cssColor(turned), expected), "\(testCase) → \(turned)")
    }
  }

  @Test func readable() throws {
    for testCase in try fixtureCases(cases, "readable") {
      let background = Self.color(testCase["background"])
      let expected = try #require(testCase["expect"]?.stringValue)
      let result = DarkMail.readableText(Self.color(testCase["text"]), background)
      #expect(Self.near(DarkMail.cssColor(result), expected), "\(testCase) → \(result)")
      #expect(DarkMail.contrast(result, background) >= DarkMail.minContrast, "\(testCase)")
    }
  }

  @Test func roles() throws {
    for testCase in try fixtureCases(cases, "roles") {
      let property = try #require(testCase["property"]?.stringValue)
      #expect(
        DarkMail.colorRole(property)?.rawValue == testCase["role"]?.stringValue, "\(property)")
    }
  }

  @Test func media() throws {
    for testCase in try fixtureCases(cases, "media") {
      let query = try #require(testCase["query"]?.stringValue)
      #expect(DarkMail.mediaApplies(query) == testCase["applies"]?.boolValue, "\(query)")
    }
  }

  @Test func ownDark() throws {
    for testCase in try fixtureCases(cases, "ownDark") {
      let signals = ColorSchemeSignals(
        media: try readingDecode(testCase["media"], as: [String].self),
        colorSchemes: try readingDecode(testCase["colorSchemes"], as: [String].self))
      #expect(DarkMail.hasOwnDarkDesign(signals) == testCase["own"]?.boolValue, "\(signals)")
    }
  }

  @Test func darkMail() throws {
    for testCase in try fixtureCases(cases, "darkMail") {
      let samples = (testCase["samples"]?.arrayValue ?? []).map { sample in
        TextSample(
          background: Self.color(sample["background"]), weight: sample["weight"]?.intValue ?? 0)
      }
      #expect(DarkMail.isDarkMail(samples) == testCase["dark"]?.boolValue, "\(testCase)")
    }
  }

  @Test func lengths() throws {
    for testCase in try fixtureCases(cases, "lengths") {
      let text = try #require(testCase["text"]?.stringValue)
      #expect(DarkMail.visibleLength(text) == testCase["length"]?.intValue, "\(text)")
    }
  }

  /// the colors in components, as `cssColor` writes them; transparent ones left out.
  private static func colorsIn(_ components: [CssComponent]) -> [String] {
    var found: [String] = []
    for component in components {
      if let color = DarkMail.componentColor(component) {
        if color.alpha > 0 { found.append(DarkMail.cssColor(color)) }
      } else if case .function(_, let arguments, _, _) = component {
        found += colorsIn(arguments)
      } else if case .block(_, let items, _) = component {
        found += colorsIn(items)
      }
    }
    return found
  }

  private static func sheetColors(_ rules: [CssRule]) -> [String] {
    rules.flatMap { rule in
      switch rule {
      case .style(_, let declarations):
        declarations.flatMap { declaration in colorsIn(declaration.value) }
      case .atRule(_, _, let nested, let declarations):
        sheetColors(nested) + declarations.flatMap { declaration in colorsIn(declaration.value) }
      }
    }
  }

  private static func declarationColors(_ style: String, _ property: String) -> [String] {
    var colors: [String] = []
    for declaration in CssSyntax(style).declarationList()
    where declaration.property.lowercased() == property {
      colors = colorsIn(declaration.value)
    }
    return colors
  }

  @Test func emails() throws {
    for testCase in try fixtureCases(cases, "emails") {
      let name = caseName(testCase)
      let html = try #require(testCase["html"]?.stringValue)
      let output = DarkMail.darkenMessageHtml(
        html, palette: palette,
        colorSchemes: try readingDecode(testCase["colorSchemes"], as: [String].self),
        plain: testCase["plain"]?.boolValue ?? false)
      if testCase["unchanged"]?.boolValue == true {
        #expect(output == html, name)
        continue
      }
      let document = try SwiftSoup.parseBodyFragment(output)
      for check in testCase["expect"]?.arrayValue ?? [] {
        let selector = try #require(check["selector"]?.stringValue)
        let element = try document.select(selector).first()
        #expect(element != nil, "\(name.rawValue) \(selector)")
        let style = try element?.attr("style") ?? ""
        if let wanted = check["color"]?.stringValue {
          let found = Self.declarationColors(style, "color").last
          #expect(Self.near(found, wanted), "\(name.rawValue) \(selector) color \(style)")
        }
        if let wanted = check["background"]?.stringValue {
          let found = Self.declarationColors(style, "background-color").last
          #expect(Self.near(found, wanted), "\(name.rawValue) \(selector) background \(style)")
        }
      }
      let sheets = try document.getElementsByTag("style").map { sheet in sheet.data() }
      let colors = Set(sheets.flatMap { sheet in Self.sheetColors(CssSyntax(sheet).styleSheet()) })
      for wanted in (testCase["sheetColors"]?.arrayValue ?? []).compactMap(\.stringValue) {
        #expect(colors.contains(wanted), "\(name.rawValue): sheet has \(wanted) in \(sheets)")
      }
      for absent in (testCase["sheetAbsent"]?.arrayValue ?? []).compactMap(\.stringValue) {
        #expect(!colors.contains(absent), "\(name.rawValue): sheet lacks \(absent) in \(sheets)")
      }
      for check in testCase["inline"]?.arrayValue ?? [] {
        let selector = try #require(check["selector"]?.stringValue)
        let property = try #require(check["property"]?.stringValue)
        let style = try document.select(selector).first()?.attr("style") ?? ""
        let found = Self.declarationColors(style, property)
        let wanted = (check["colors"]?.arrayValue ?? []).compactMap(\.stringValue)
        #expect(found.count == wanted.count, "\(name.rawValue) inline \(property) \(style)")
        for (have, want) in zip(found, wanted) {
          #expect(Self.near(have, want), "\(name.rawValue) inline \(property) \(style)")
        }
      }
    }
  }

  @Test func sameHtmlForTheSamePalette() {
    let html =
      "<style>.box { background: #ffffff; color: #333333; }</style>"
      + "<div class=\"box\">Hello there, a line of text.</div>"
    let first = DarkMail.darkenMessageHtml(html, palette: palette)
    #expect(DarkMail.darkenMessageHtml(html, palette: palette) == first)
    let other = DarkPalette(
      page: Rgba(red: 40, green: 10, blue: 10, alpha: 1), text: palette.text, link: palette.link)
    #expect(DarkMail.darkenMessageHtml(html, palette: other) != first)
  }

  @Test func pastTheElementLimitShowsAsItIs() {
    let html =
      "<div style=\"background-color:#ffffff;color:#000000\">"
      + String(repeating: "<span>word</span>", count: 20_001) + "</div>"
    #expect(DarkMail.darkenMessageHtml(html, palette: palette) == html)
  }

  @Test func cssColorsMatchTheSharedFile() throws {
    let url = sharedFolder.appendingPathComponent("themes/css-colors.json")
    let shared = try #require(JSONValue.parse(Data(contentsOf: url))?.objectValue)
    var channels: [String: [Int]] = [:]
    for (name, value) in shared where name != "_doc" {
      channels[name] = (value.arrayValue ?? []).compactMap(\.intValue)
    }
    #expect(GeneratedCssColors.channels == channels)
  }
}
