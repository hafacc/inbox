import Foundation
import Testing

@testable import InboxCore

@Suite struct AddressNoticeFixtureTests {
  @Test func cases() throws {
    let cases = try #require(try fixture("address-notice-fixtures.json")["cases"]?.arrayValue)
    #expect(!cases.isEmpty)
    for testCase in cases {
      let setup = try testCase["setup"].flatMap { value in
        value.isNull ? nil : try value.decode(SetupState.self)
      }
      let now = try #require(testCase["now"]?.int64Value)
      #expect(
        AddressNotice.addressTrouble(setup, now: now)?.rawValue
          == testCase["expect"]?.stringValue, caseName(testCase))
      #expect(
        AddressNotice.addressNoticeState(setup, now: now)?.rawValue
          == testCase["notice"]?.stringValue, caseName(testCase))
    }
  }
}

@Suite struct AddressNoticeTextTests {
  @Test func saysWhySetupNeedsTheUser() {
    let now: Int64 = 10_000_000
    #expect(AddressNotice.noticeText(nil, now: now) == nil)
    #expect(
      AddressNotice.noticeText(
        SetupState(status: "pending", errorCode: nil, updatedAt: now - 1000), now: now) == nil)
    #expect(
      AddressNotice.noticeText(
        SetupState(status: "pending", errorCode: "confirm-by-hand", updatedAt: now), now: now)
        == "Open the link in the email from Cloudflare to finish. Check Spam too.")
    #expect(
      AddressNotice.noticeText(
        SetupState(status: "pending", errorCode: "not-configured", updatedAt: now), now: now)
        == "@hafa.cc addresses aren't available yet.")
    #expect(
      AddressNotice.noticeText(
        SetupState(
          status: "verifying", errorCode: "cloudflare",
          updatedAt: now - AddressNotice.setupStallMs - 1), now: now) == "Setup has stalled.")
  }
}

@Suite struct AddressStatusTextTests {
  @Test func saysWhereSetupStands() {
    #expect(AddressNotice.statusText("pending", address: "sam@hafa.cc") == "Setting up…")
    #expect(
      AddressNotice.statusText("verifying", address: "sam@hafa.cc")
        == "Confirming your Gmail address…")
    #expect(
      AddressNotice.statusText("active", address: "sam@hafa.cc")
        == "Mail to sam@hafa.cc arrives here.")
    #expect(AddressNotice.statusText("releasing", address: "sam@hafa.cc") == "Releasing…")
    #expect(AddressNotice.statusText(nil, address: "sam@hafa.cc") == "")
  }
}
