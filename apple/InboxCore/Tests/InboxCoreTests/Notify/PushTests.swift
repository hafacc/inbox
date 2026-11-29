import Testing

@testable import InboxCore

// android's PushTest, for the account check (the rest of the push is read in the app).
@Suite struct PushTests {
  @Test func showsOnlyPushesForTheAccountSignedIn() {
    let account = "me@gmail.example.com"
    #expect(Push.isForAccount(account, signedInEmail: "me@gmail.example.com"))
    #expect(Push.isForAccount(account, signedInEmail: " Me@Gmail.example.com "))
    #expect(!Push.isForAccount(account, signedInEmail: "other@gmail.example.com"))
    #expect(!Push.isForAccount(account, signedInEmail: nil))
    #expect(!Push.isForAccount("", signedInEmail: "me@gmail.example.com"))
  }
}
