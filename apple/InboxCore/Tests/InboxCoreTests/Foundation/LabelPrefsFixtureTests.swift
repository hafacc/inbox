import Foundation
import Testing

@testable import InboxCore

@Suite struct LabelPrefsFixtureTests {
  @Test func prefs() throws {
    let cases = try #require(try fixture("label-prefs-fixtures.json")["prefs"]?.arrayValue)
    #expect(!cases.isEmpty)
    for testCase in cases {
      let label = try #require(testCase["label"]).decode(LabelBasis.self)
      let expected = try #require(testCase["expect"]).decode(LabelPrefs.self)
      #expect(
        LabelPrefsRules.labelPrefsFrom(testCase["stored"], label: label) == expected,
        caseName(testCase))
    }
  }

  @Test func iconIdsAreUniqueAndPlain() {
    let ids = LabelPrefsRules.labelIcons.map(\.id)
    #expect(Set(ids).count == ids.count)
    for id in ids {
      #expect(id.wholeMatch(of: /[a-z][a-z-]*/) != nil, Comment(rawValue: id))
    }
  }

  @Test func categoriesEachHaveTheirOwnColorAndAnIcon() {
    let tones = Array(LabelPrefsRules.categoryTones.values)
    #expect(Set(LabelPrefsRules.categoryTones.keys) == Set(LabelPrefsRules.categoryIcons.keys))
    #expect(Set(tones).count == tones.count)
    #expect(
      LabelPrefsRules.categoryTones.count == GeneratedLabelIcons.data.categoryTones.count,
      "every category tone is a label tone")
    let swatchTones = Set(LabelPrefsRules.labelSwatches.map(\.tone))
    for tone in tones { #expect(swatchTones.contains(tone)) }
  }

  @Test func eachSwatchFoldsToItsOwnTone() {
    for swatch in LabelPrefsRules.labelSwatches {
      #expect(Themes.labelTone(swatch.color.backgroundColor) == swatch.tone)
    }
  }
}
