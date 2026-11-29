import Foundation
import Testing

@testable import InboxCore

/// runs `shared/testdata/pgp-fixtures.json`, so iOS opens and builds what web and Android do.
@Suite struct PgpFixtureTests {
  let fixtures: JSONValue
  private let keys = PgpFixtureMessages.keys

  init() throws {
    fixtures = try fixture("pgp-fixtures.json")
  }

  private func cases(_ name: String) throws -> [JSONValue] {
    let section = try #require(fixtures[name]?.arrayValue)
    #expect(!section.isEmpty, Comment(rawValue: name))
    return section
  }

  private func string(_ value: JSONValue?) throws -> String {
    try #require(value?.stringValue)
  }

  private func hex(_ value: JSONValue?) throws -> [UInt8] {
    try #require(Pgp.fromHex(try string(value)))
  }

  private func strings(_ value: JSONValue?) throws -> [String] {
    try #require(value).decode([String].self)
  }

  private func kdf(_ value: JSONValue?) throws -> RecoveryKdf {
    try #require(value).decode(RecoveryKdf.self)
  }

  @Test func wordlistMatchesTheSharedFile() throws {
    let text = try String(
      contentsOf: sharedFolder.appendingPathComponent(
        "wordlists/eff_large_wordlist.txt"), encoding: .utf8)
    let words = text.split(separator: "\n").compactMap { line in
      line.split(separator: "\t").last.map { word in
        word.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    #expect(Pgp.effLargeWordlist == words)
    #expect(Pgp.effLargeWordlist.count == 7776)
    #expect(Pgp.effLargeWordlist.first == "abacus")
    #expect(Pgp.effLargeWordlist.last == "zoom")
  }

  @Test func sealAndUnseal() throws {
    for testCase in try cases("seal") {
      let secret = try hex(testCase["secretHex"])
      let sealed = try string(testCase["sealed"])
      let plaintext = try string(testCase["plaintext"])
      #expect(try Pgp.seal(secret, plaintext, iv: try hex(testCase["ivHex"])) == sealed)
      #expect(try Pgp.unseal(secret, sealed) == plaintext)
    }
    for testCase in try cases("unsealFailures") {
      let secret = try hex(testCase["secretHex"])
      let sealed = try string(testCase["sealed"])
      #expect(throws: SealError.self, caseName(testCase)) { try Pgp.unseal(secret, sealed) }
    }
    let secret = [UInt8](repeating: 0, count: 32)
    #expect(try Pgp.seal(secret, "x") != Pgp.seal(secret, "x"))
    #expect(throws: SealError.self) { try Pgp.seal([UInt8](repeating: 0, count: 16), "x") }
  }

  @Test func phraseWords() throws {
    for testCase in try cases("phraseWords") {
      let words = try strings(testCase["words"])
      #expect(try Pgp.wordsFromBytes(try hex(testCase["bytesHex"]), count: words.count) == words)
    }
  }

  @Test func parsesPhrases() throws {
    for testCase in try cases("parsePhrase") {
      let expected = ParsedPhrase(
        words: try strings(testCase["words"]),
        unknown: try #require(testCase["unknown"]).decode([Int].self),
        normalized: testCase["normalized"]?.stringValue)
      #expect(Pgp.parsePhrase(try string(testCase["input"])) == expected)
    }
    let phrase = Pgp.generatePhrase()
    #expect(Pgp.parsePhrase(phrase).normalized == phrase)
  }

  @Test func recovery() throws {
    for testCase in try cases("recovery") {
      let secret = try Pgp.recoverySecret(
        try string(testCase["phrase"]), salt: try hex(testCase["saltHex"]),
        kdf: try kdf(testCase["kdf"]))
      #expect(Pgp.toHex(secret) == (try string(testCase["secretHex"])))
      let sealed = try #require(testCase["sealed"]).decode(RecoverySealed.self)
      #expect(
        try Pgp.unsealWithPhrase(try string(testCase["phraseTyped"]), sealed: sealed)
          == (try string(testCase["plaintext"])))
    }
  }

  @Test func recoveryRoundTripsWithCheapSettings() throws {
    let cheap = RecoveryKdf(name: "argon2id", memoryKiB: 1024, iterations: 1, parallelism: 1)
    let phrase = Pgp.generatePhrase()
    let sealed = try Pgp.sealWithPhrase(phrase, privateKey: "secret key", kdf: cheap)
    #expect(sealed.kdf == cheap)
    #expect(try Pgp.unsealWithPhrase(phrase, sealed: sealed) == "secret key")
    #expect(throws: SealError.self) {
      try Pgp.unsealWithPhrase(Pgp.generatePhrase(), sealed: sealed)
    }
    #expect(throws: PgpInputError.self) { try Pgp.sealWithPhrase("not a phrase", privateKey: "x") }
  }

  @Test func wkd() throws {
    for testCase in try cases("wkd") {
      let address = try string(testCase["address"])
      let local = String(address.split(separator: "@")[0])
      #expect(Pgp.wkdHash(local) == (try string(testCase["hash"])))
      #expect(
        try Pgp.wkdUrls(address)
          == WkdUrls(
            advanced: try string(testCase["advanced"]), direct: try string(testCase["direct"])))
    }
    for testCase in try cases("zbase32") {
      #expect(Pgp.zbase32(try hex(testCase["hex"])) == (try string(testCase["encoded"])))
    }
  }

  @Test func decisions() throws {
    for testCase in try cases("decision") {
      let withKeys = try strings(testCase["withKeys"])
      let recipients = try strings(testCase["recipients"])
      var known: [String: String?] = [:]
      for recipient in recipients {
        known[recipient.lowercased()] = withKeys.contains(recipient.lowercased()) ? "key" : nil
      }
      let expect = try #require(testCase["expect"])
      let expected = EncryptionDecision(
        encrypt: try #require(expect["encrypt"]?.boolValue as Bool?),
        reason: try #require(EncryptionReason(rawValue: expect["reason"]?.stringValue ?? "")),
        missing: try strings(expect["missing"]),
        warn: expect["warn"]?.boolValue ?? false)
      #expect(
        Pgp.encryptionDecision(
          from: try string(testCase["from"]), recipients: recipients, keys: known,
          hasOwnKey: testCase["hasOwnKey"]?.boolValue ?? true) == expected,
        Comment(rawValue: "\(testCase)"))
    }
  }

  @Test func plainReasons() throws {
    for testCase in try cases("plainReason") {
      #expect(
        Pgp.plainReasonOf(try string(testCase["value"]))?.rawValue
          == testCase["expect"]?.stringValue,
        Comment(rawValue: "\(testCase)"))
    }
  }

  @Test func picksUsableKeys() throws {
    let bob = keys["bob"]!
    let binary = try Pgp.dearmor(bob.publicKey)
    let picked = try #require(Pgp.keyFromAnswer(binary, address: "BOB@example.com"))
    #expect(try Pgp.dearmor(picked) == binary)
    #expect(Pgp.keyFromAnswer(bob.publicKey, address: "bob@example.com") != nil)
    #expect(Pgp.keyFromAnswer(bob.publicKey, address: "eve@example.com") == nil)
    #expect(Pgp.keyFromAnswer(bob.privateKey, address: "bob@example.com") == nil)
    #expect(Pgp.keyFromAnswer([1, 2, 3], address: "bob@example.com") == nil)
    #expect(try Pgp.fingerprintOf(bob.publicKey) == bob.fingerprint)
    #expect(try Pgp.fingerprintOf(bob.privateKey) == bob.fingerprint)
  }

  @Test func autocrypt() throws {
    let autocrypt = try #require(fixtures["autocrypt"])
    for testCase in try #require(autocrypt["build"]?.arrayValue) {
      #expect(
        try Pgp.autocryptHeaderValue(
          address: try string(testCase["address"]), publicKey: try string(testCase["publicKey"]))
          == (try string(testCase["value"])))
    }
    for testCase in try #require(autocrypt["parse"]?.arrayValue) {
      let parsed = Pgp.parseAutocrypt(try string(testCase["value"]))
      let actual = parsed.map { header in
        [
          "addr": header.addr, "preferEncrypt": header.preferEncrypt,
          "keydata": Pgp.toBase64(header.keydata),
        ]
      }
      let expect = try testCase["expect"].flatMap { value in
        value == .null ? nil : try value.decode([String: String].self)
      }
      #expect(actual == expect, Comment(rawValue: testCase["value"]?.stringValue ?? "?"))
    }
    for testCase in try #require(autocrypt["for"]?.arrayValue) {
      #expect(
        Pgp.autocryptFor(
          try strings(testCase["values"]), fromAddress: try string(testCase["from"]))?
          .addr == testCase["expect"]?.stringValue)
    }
    let address = PgpFixtureMessages.address("alice")
    let parsed = try #require(
      Pgp.parseAutocrypt(
        try Pgp.autocryptHeaderValue(address: address, publicKey: keys["alice"]!.publicKey)))
    #expect(Pgp.keyFromAnswer(parsed.keydata, address: address) != nil)
  }

  @Test func protectsAndAssembles() throws {
    for testCase in try cases("protect") {
      let mime = try string(testCase["mime"])
      let input = try ComposeFixtureTests().mimeInput(try #require(testCase["composeInput"]))
      #expect(try ComposeMime.buildMime(input) == mime)
      let outerHeaders = try strings(testCase["outerHeaders"])
      #expect(
        try Pgp.protectedParts(mime)
          == ProtectedParts(outerHeaders: outerHeaders, inner: try string(testCase["inner"])))
      #expect(
        Pgp.assemblePgpMime(
          outerHeaders: outerHeaders, armored: try string(testCase["placeholder"]),
          boundary: try string(testCase["boundary"])) == (try string(testCase["assembled"])))
    }
  }

  @Test func encryptsSoTheRecipientGetsTheInnerPartBack() throws {
    let alice = keys["alice"]!
    let bob = keys["bob"]!
    for testCase in try cases("protect") {
      let encrypted = try Pgp.encryptMime(
        try string(testCase["mime"]), encryptionKeys: [bob.publicKey, alice.publicKey],
        signingKey: alice.privateKey, boundary: try string(testCase["boundary"]))
      let parsed = Pgp.parseMime(Array(encrypted.utf8))
      #expect(parsed.type == "multipart/encrypted")
      #expect(parsed.params["protocol"] == "application/pgp-encrypted")
      #expect(Pgp.encryptionKind(parsed) == .pgpMime)
      #expect(!encrypted.contains("noon"))
      #expect(encrypted.contains("Subject: ...\r\n"))
      for reader in [bob, alice] {
        let opened = try Pgp.decryptMessage(
          Array(encrypted.utf8), decryptionKeys: [reader.privateKey],
          verificationKeys: [alice.publicKey])
        #expect(opened.entity.raw == Array(try string(testCase["inner"]).utf8))
        #expect(opened.signature.status == .valid)
      }
    }
  }

  @Test func decrypts() throws {
    for testCase in try cases("decrypt") {
      let message = try PgpFixtureMessages.message(testCase)
      let expect = try #require(testCase["expect"])
      let decryptionKey = keys[try string(testCase["decryptionKey"])]!.privateKey
      let verificationKeys = try strings(testCase["verificationKeys"]).map { id in
        keys[id]!.publicKey
      }
      let result: DecryptedMessage
      do {
        result = try Pgp.decryptMessage(
          message, decryptionKeys: [decryptionKey], verificationKeys: verificationKeys)
      } catch let error as PgpError {
        #expect(error.code.rawValue == expect["error"]?.stringValue, caseName(testCase))
        continue
      }
      #expect(expect["error"] == nil, caseName(testCase))
      let outerKind = Pgp.encryptionKind(Pgp.parseMime(message))
      #expect(outerKind == result.kind, caseName(testCase))
      #expect(result.kind.rawValue == expect["kind"]?.stringValue, caseName(testCase))
      #expect(
        result.signature.status.rawValue == expect["signature"]?.stringValue, caseName(testCase))
      let protectedHeaders = try expect["protectedHeaders"].flatMap { value in
        value == .null ? nil : try value.decode([String: String].self)
      }
      #expect(result.protectedHeaders == protectedHeaders, caseName(testCase))
      #expect(
        result.mismatchedHeaders == (try strings(expect["mismatchedHeaders"])), caseName(testCase))
      #expect(result.entity.type == expect["type"]?.stringValue, caseName(testCase))
      let text = Pgp.walk(result.entity).first { entity in entity.type == "text/plain" }
      #expect(text.map(Pgp.decodedText) == expect["text"]?.stringValue, caseName(testCase))
    }
  }

  @Test func headerDecode() throws {
    for testCase in try cases("headerDecode") {
      let value = try string(testCase["value"])
      #expect(
        Pgp.decodeHeaderValue(value) == (try string(testCase["expect"])), Comment(rawValue: value))
    }
  }

  @Test func contentType() throws {
    for testCase in try cases("contentType") {
      let expect = try #require(testCase["expect"])
      let long = String(repeating: "x", count: testCase["long"]?.intValue ?? 0)
      let parsed = Pgp.parseContentType(
        try string(testCase["value"]).replacingOccurrences(of: "{{long}}", with: long))
      #expect(parsed.type == expect["type"]?.stringValue, caseName(testCase))
      #expect(
        parsed.params == (try #require(expect["params"]).decode([String: String].self)),
        caseName(testCase))
    }
  }

  @Test func generatedKeysCarryTheAddressAndWorkAtOnce() throws {
    let pair = try Pgp.generateKeyPair(address: "dev@hafa.cc", name: "")
    #expect(pair.publicKey.contains("BEGIN PGP PUBLIC KEY BLOCK"))
    #expect(pair.privateKey.contains("BEGIN PGP PRIVATE KEY BLOCK"))
    let key = try Pgp.readPublicKey(pair.publicKey)
    #expect(key.userIds == ["<dev@hafa.cc>"])
    #expect(try Pgp.fingerprintOf(pair.publicKey) == pair.fingerprint)
    #expect(try Pgp.fingerprintOf(pair.privateKey) == pair.fingerprint)
    #expect(key.algorithm == 22)
    #expect(Pgp.keyFromAnswer(pair.publicKey, address: "dev@hafa.cc") != nil)
    let bob = keys["bob"]!
    let mime =
      "From: <dev@hafa.cc>\r\nTo: <bob@example.com>\r\nSubject: Hi\r\n"
      + "Content-Type: text/plain; charset=UTF-8\r\n\r\nHello\r\n"
    let encrypted = try Pgp.encryptMime(
      mime, encryptionKeys: [bob.publicKey, pair.publicKey], signingKey: pair.privateKey,
      boundary: "b")
    let opened = try Pgp.decryptMessage(
      Array(encrypted.utf8), decryptionKeys: [bob.privateKey], verificationKeys: [pair.publicKey])
    #expect(opened.signature.status == .valid)
    #expect(opened.protectedHeaders?["subject"] == "Hi")
    #expect(throws: PgpError.self) {
      try Pgp.decryptMessage(
        Array(encrypted.utf8), decryptionKeys: [keys["carol"]!.privateKey], verificationKeys: [])
    }
  }

  @Test func base64BodiesKeepTheirLastBytes() {
    let entity = Pgp.parseMime(
      Array("Content-Transfer-Encoding: base64\r\n\r\nQUJD\r\nRA==\r\n".utf8))
    #expect(Pgp.decodedBody(entity) == Array("ABCD".utf8))
  }
}
