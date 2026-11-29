import Foundation
import Testing

@testable import InboxCore

@Suite struct SanitizeFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("sanitize-fixtures.json")
  }

  private func stringMap(_ value: JSONValue?) -> [String: String] {
    (value?.objectValue ?? [:]).compactMapValues { entry in entry.stringValue }
  }

  /// the output as the fixture compares it: `<br />` as `<br>`, no whitespace between tags, and
  /// other whitespace runs as one space.
  private func normalized(_ html: String) -> String {
    html.replacing(/<br\s*\/>/, with: "<br>")
      .replacing(/>\s+</, with: "><")
      .replacing(/\s+/, with: " ")
  }

  @Test func cleaning() throws {
    for testCase in try fixtureCases(cases, "cases") {
      let html = try #require(testCase["html"]?.stringValue)
      let clean = EmailHtml.cleanMessageHtml(
        html, cidUrls: stringMap(testCase["cidUrls"]),
        cidMissing: stringMap(testCase["cidMissing"]))
      #expect(clean.hasRemoteImages == testCase["hasRemoteImages"]?.boolValue, caseName(testCase))
      #expect(
        clean.colorSchemes
          == (testCase["colorSchemes"]?.arrayValue ?? []).compactMap(\.stringValue),
        caseName(testCase))
      let output = normalized(clean.html)
      for wanted in (testCase["contains"]?.arrayValue ?? []).compactMap(\.stringValue) {
        #expect(output.contains(wanted), "\(caseName(testCase)): \(wanted) in \(output)")
      }
      for unwanted in (testCase["absent"]?.arrayValue ?? []).compactMap(\.stringValue) {
        #expect(
          !output.lowercased().contains(unwanted.lowercased()),
          "\(caseName(testCase)): \(unwanted) not in \(output)")
      }
    }
  }

  @Test func missingLabels() throws {
    for testCase in try fixtureCases(cases, "missingLabels") {
      let filename = try #require(testCase["filename"]?.stringValue)
      let size = try #require(testCase["size"]?.int64Value)
      #expect(
        EmailHtml.missingPartLabel(filename, size: size) == testCase["expect"]?.stringValue,
        "\(filename)")
    }
  }

  @Test func opensOnline() {
    #expect(EmailHtml.opensOnline == cases["opensOnline"]?.stringValue)
  }
}
