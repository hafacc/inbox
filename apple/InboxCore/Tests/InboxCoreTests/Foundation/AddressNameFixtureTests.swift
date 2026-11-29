import Foundation
import Testing

@testable import InboxCore

@Suite struct AddressNameFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("address-name-fixtures.json")
  }

  private func json(_ check: NameCheck) -> JSONValue {
    switch check {
    case .ok(let name): .object(["ok": .bool(true), "name": .string(name)])
    case .refused(let problem): .object(["ok": .bool(false), "problem": .string(problem.rawValue)])
    }
  }

  @Test func checks() throws {
    let checks = try #require(cases["checks"]?.arrayValue)
    #expect(!checks.isEmpty)
    for testCase in checks {
      let input = try #require(testCase["input"]?.stringValue)
      #expect(json(AddressName.checkName(input)) == testCase["expect"], caseName(testCase))
    }
  }

  @Test func refusals() throws {
    let refusals = try #require(cases["refusals"]?.arrayValue)
    #expect(!refusals.isEmpty)
    for testCase in refusals {
      let reason = testCase["reason"]?.stringValue
      #expect(
        AddressName.reasonText(reason, address: testCase["address"]?.stringValue)
          == testCase["text"]?.stringValue, Comment(rawValue: reason ?? "null"))
    }
  }

  @Test func everyReservedNameIsRefused() {
    for name in AddressName.reservedNames {
      #expect(AddressName.checkName(name) == .refused(problem: .reserved), Comment(rawValue: name))
      let dotted = "\(name.prefix(1)).\(name.dropFirst())"
      #expect(
        AddressName.checkName(dotted) == .refused(problem: .reserved), Comment(rawValue: dotted))
    }
  }

  @Test func addressesAndNamesConvert() {
    #expect(AddressName.addressOf("test") == "test@hafa.cc")
    #expect(AddressName.nameOf("test@hafa.cc") == "test")
    #expect(AddressName.nameOf("ana") == "ana")
  }
}
