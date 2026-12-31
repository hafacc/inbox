import Foundation
import Testing

@testable import InboxCore

// android's ComposeHelpersTest cases for the image reference, contact suggestions, the forward
// body and the inline images a message carries.
@Suite struct ComposeHelperTests {
  @Test func imageReferencesUseTheNameWithoutItsExtensionAsAlt() {
    #expect(
      ComposeEdits.imageMarkdown("photo [1].jpg", contentId: "abc@inbox")
        == "![photo 1](cid:abc@inbox)")
  }

  @Test func imagePiecesSplitWordsFromInlineImages() {
    #expect(
      ComposeEdits.imagePieces("see ![a](cid:1@inbox)![](CID:2@inbox) and ![no](https://x.example)")
        == [
          .words("see "), .image(alt: "a", contentId: "1@inbox"),
          .image(alt: "", contentId: "2@inbox"), .words(" and ![no](https://x.example)"),
        ])
    #expect(ComposeEdits.imagePieces("") == [])
  }

  @Test func contactsMatchNamesAndAddressesSavedBeforeOtherSkippingAdded() {
    let contacts = [
      Contact(
        resourceName: "otherContacts/1", name: "", emails: ["sam@proton.example.net"], other: true,
        photoUrl: nil),
      Contact(
        resourceName: "people/1", name: "Sam Okafor", emails: ["sam@okafor.example.net"],
        other: false, photoUrl: nil),
      Contact(
        resourceName: "people/2", name: "Ana Samuels", emails: ["ana@example.com"], other: false,
        photoUrl: nil),
      Contact(
        resourceName: "people/3", name: "Bob", emails: ["bob@example.com"], other: false,
        photoUrl: nil),
    ]
    #expect(
      ContactMatch.suggestContacts(contacts, query: "sam").map(\.email) == [
        "sam@okafor.example.net", "ana@example.com", "sam@proton.example.net",
      ])
    #expect(
      ContactMatch.suggestContacts(
        contacts, query: "sam", exclude: ["sam@okafor.example.net", "ana@example.com"]
      ).map(\.email) == ["sam@proton.example.net"])
    #expect(ContactMatch.suggestContacts(contacts, query: " ").isEmpty)
  }

  @Test func forwardQuotesTheOriginalUnderAHeader() {
    let markdown = ComposeForward.forwardMarkdown(
      from: Mailbox(name: "Sam", email: "sam@proton.example.net"), date: 0, subject: "Lease",
      to: [], cc: [], text: "Hello\nthere", timeZone: TimeZone(identifier: "UTC")!)
    #expect(markdown.contains("---------- Forwarded message ---------"))
    #expect(markdown.contains("Date: Thu, Jan 1, 1970 at 00:00"))
    #expect(markdown.hasSuffix("> Hello\n> there"))
  }

  @Test func inlineImagesTheBodyDroppedAreLeftOutOfTheMessage() {
    #expect(ComposeEdits.sendsInlineImage("keep", markdown: "![a](cid:keep)", quoteHtml: nil))
    #expect(!ComposeEdits.sendsInlineImage("gone", markdown: "![a](cid:keep)", quoteHtml: nil))
    #expect(
      ComposeEdits.sendsInlineImage(
        "q", markdown: "", quoteHtml: "<p>Hi</p><img src=\"cid:q\">"))
  }
}
