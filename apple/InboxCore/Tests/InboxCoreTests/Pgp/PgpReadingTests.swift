import Foundation
import Testing

@testable import InboxCore

/// turning decrypted mail into what the reader shows, and searching inside it.
@Suite struct PgpReadingTests {
  let fixtures: JSONValue
  private let keys = PgpFixtureMessages.keys

  private let outer = GmailMessage(
    id: "m1", threadId: "t1",
    payload: GmailMessagePart(
      mimeType: "multipart/encrypted",
      headers: [
        GmailHeader(name: "From", value: "Bob Test <bob@example.com>"),
        GmailHeader(name: "To", value: "Alice Test <test@hafa.cc>"),
        GmailHeader(name: "Subject", value: "..."),
        GmailHeader(name: "Message-ID", value: "<m1@example.com>"),
      ]))

  init() throws {
    fixtures = try fixture("pgp-fixtures.json")
  }

  private func decryptCase(_ name: String? = nil) throws -> JSONValue {
    let cases = try #require(fixtures["decrypt"]?.arrayValue)
    return try #require(
      name.map { wanted in cases.first { testCase in testCase["name"]?.stringValue == wanted } }
        ?? cases.first)
  }

  private func query(_ text: String) -> ParsedQuery {
    Search.parseQuery(text, cursor: nil)
  }

  @Test func showsTheProtectedHeadersAndInnerBody() throws {
    let decrypted = try Pgp.decryptMessage(
      try PgpFixtureMessages.message(try decryptCase()),
      decryptionKeys: [keys["alice"]!.privateKey], verificationKeys: [keys["bob"]!.publicKey])
    #expect(Pgp.isEncryptedMessage(outer))
    let mail = Pgp.decryptedMail(outer, decrypted)
    let payload = try #require(mail.message.payload)
    #expect(payload.header("Subject") == "Re: Plans for Thursday — café?")
    #expect(
      Mime.parseAddress(payload.header("From") ?? "")
        == Mailbox(name: "Bob Test", email: "bob@example.com"))
    #expect(Mime.extractBody(payload.mimePart).text == "Noon works. ☕")
    #expect(mail.snippet == "Noon works. ☕")
    #expect(payload.header("Message-ID") == "<m1@example.com>")
    #expect(mail.lock == MessageLock(state: .open, signature: .valid))
    #expect(Pgp.matchesDecrypted(query("noon"), mail.message))
    #expect(Pgp.matchesDecrypted(query("NOON café"), mail.message))
    #expect(!Pgp.matchesDecrypted(query("noon dinner"), mail.message))
    #expect(!Pgp.matchesDecrypted(query("noon -café"), mail.message))
    #expect(Pgp.matchesDecrypted(query("noon -dinner"), mail.message))
  }

  @Test func anUnvouchedInnerSenderShowsTheOuterOneAndIsFlagged() throws {
    let testCase = try decryptCase("unsigned: inner From is not trusted over the outer one")
    let mail = try Pgp.decryptedRawMail(
      id: "m2", threadId: "t2", labelIds: nil, bytes: try PgpFixtureMessages.message(testCase),
      decryptionKeys: [keys["alice"]!.privateKey], verificationKeys: [keys["bob"]!.publicKey])
    #expect(
      Mime.parseAddress(mail.message.payload?.header("From") ?? "")
        == Mailbox(name: "Mallory", email: "mallory@example.net"))
    #expect(mail.lock == MessageLock(state: .open, signature: .unsigned, mismatched: ["from"]))
  }

  @Test func aListWrappedPgpMimeMessageIsEncrypted() {
    var wrapped = outer
    wrapped.payload = GmailMessagePart(
      mimeType: "multipart/mixed",
      parts: [
        GmailMessagePart(mimeType: "multipart/encrypted"), GmailMessagePart(mimeType: "text/plain"),
      ])
    #expect(Pgp.isEncryptedMessage(wrapped))
    #expect(
      !Pgp.isEncryptedMessage(
        GmailMessage(id: "plain", payload: GmailMessagePart(mimeType: "text/plain"))))
  }

  @Test func attachmentsComeOutWhole() throws {
    let inner = Pgp.parseMime(
      Array(
        ("Content-Type: multipart/mixed; boundary=\"b\"\r\n\r\n--b\r\nContent-Type: text/plain\r\n\r\n"
          + "See attached.\r\n--b\r\nContent-Type: application/pdf; name=\"x.pdf\"\r\n"
          + "Content-Disposition: attachment; filename*=UTF-8''caf%C3%A9.pdf\r\n"
          + "Content-Transfer-Encoding: base64\r\n\r\nQUJD\r\nRA==\r\n--b--\r\n").utf8))
    let decrypted = DecryptedMessage(
      kind: .pgpMime, entity: inner, protectedHeaders: nil, mismatchedHeaders: [],
      signature: SignatureResult(status: .unsigned, keyId: nil))
    let mail = Pgp.decryptedMail(outer, decrypted)
    let body = Mime.extractBody(try #require(mail.message.payload).mimePart)
    let attachment = try #require(body.attachments.first)
    #expect(body.attachments.count == 1)
    #expect(attachment.filename == "café.pdf")
    #expect(Mime.decodeBase64Url(try #require(attachment.data)) == Array("ABCD".utf8))
    #expect(body.text == "See attached.")
    let locked = Pgp.lockedMessage(outer)
    #expect(locked.payload?.header("Subject") == "...")
    #expect(Mime.extractBody(try #require(locked.payload).mimePart).text == nil)
  }

  @Test func encryptedSearchKeepsOperatorsAndDropsWords() {
    #expect(
      Pgp.encryptedSearchQuery(query("from:bob lunch")) == "from:bob \(Pgp.encryptedMailQuery)")
    #expect(Pgp.encryptedSearchQuery(query("lunch plans")) == Pgp.encryptedMailQuery)
    #expect(Pgp.encryptedSearchQuery(query("from:bob")) == nil)
    #expect(
      Pgp.encryptedSearchQuery(query("is:pinned is:done lease"))
        == "is:starred -in:inbox \(Pgp.encryptedMailQuery)")
  }

  @Test func warnsOnlyWhenInnerAddressHeadersWereSetAside() {
    #expect(Pgp.mismatchWarning(MessageLock(state: .open, signature: .valid)) == nil)
    #expect(
      Pgp.mismatchWarning(MessageLock(state: .open, signature: .unknownKey, mismatched: ["from"]))
        == "The sender inside this encrypted message doesn't match its signature; showing the outside one."
    )
  }

  @Test func autocryptAndSenderComeFromTheHeaders() {
    var message = outer
    message.payload?.headers?.append(
      GmailHeader(name: "Autocrypt", value: "addr=bob@example.com; keydata=AA"))
    #expect(Pgp.autocryptValues(message) == ["addr=bob@example.com; keydata=AA"])
    #expect(Pgp.senderAddress(message) == "bob@example.com")
  }
}
