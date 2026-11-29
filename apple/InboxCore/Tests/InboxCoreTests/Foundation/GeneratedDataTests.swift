import Foundation
import Testing

@testable import InboxCore

/// checks the Swift copies of `shared/` data files equal the files, so they can't drift.
@Suite struct GeneratedDataTests {
  private func shared<Value: Decodable>(_ path: String, as type: Value.Type) throws -> Value {
    try JSONDecoder().decode(
      type, from: Data(contentsOf: sharedFolder.appendingPathComponent(path)))
  }

  @Test func reservedNames() throws {
    let names = try shared("address/reserved-names.json", as: ReservedNamesData.self)
    #expect(GeneratedReservedNames.names == names)
  }

  @Test func themes() throws {
    let palette = try shared("themes/themes.json", as: ThemesData.self)
    #expect(GeneratedThemes.palette == palette)
  }

  @Test func labelIcons() throws {
    let icons = try shared("themes/label-icons.json", as: LabelIconsData.self)
    #expect(GeneratedLabelIcons.data == icons)
  }

  /// every theme id in the file is one ``ThemeId`` names, and the default is one of them.
  @Test func themeIdsAreKnown() {
    #expect(Themes.themes.count == GeneratedThemes.palette.themes.count)
    #expect(ThemeId(rawValue: GeneratedThemes.palette.defaultTheme) != nil)
    #expect(Set(Themes.themes.map(\.id)) == Set(ThemeId.allCases))
  }

  /// `PALETTE_VERSION`: over the file's JSON as `JSON.stringify` writes it (the file with the
  /// whitespace between tokens dropped, as it has no escapes), hash = hash * 31 + UTF-16 unit, as a
  /// signed 32-bit number, then its unsigned value in base 36.
  @Test func paletteVersion() throws {
    let text = try String(
      contentsOf: sharedFolder.appendingPathComponent("themes/themes.json"), encoding: .utf8)
    #expect(!text.contains("\\"))
    var minified: [UInt16] = []
    var inString = false
    for unit in text.utf16 {
      if unit == UInt16(UInt8(ascii: "\"")) { inString.toggle() }
      if inString || unit == UInt16(UInt8(ascii: "\"")) || !" \n\r\t".utf16.contains(unit) {
        minified.append(unit)
      }
    }
    var hash: UInt32 = 0
    for unit in minified { hash = hash &* 31 &+ UInt32(unit) }
    #expect(String(hash, radix: 36) == GeneratedThemes.paletteVersion)
  }
}
