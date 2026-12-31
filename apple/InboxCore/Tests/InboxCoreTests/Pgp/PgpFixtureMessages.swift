import Foundation
import Testing

@testable import InboxCore

/// test-only: key pairs made fresh on every run for the people in pgp-fixtures.json, and the
/// messages its decrypt cases describe, built with those keys; a port of Android's
/// FixtureMessages.kt and shared/src/pgp/test-fixtures.ts.
enum PgpFixtureMessages {
  static let keyDate = Date(timeIntervalSince1970: 1_767_225_600)  // 2026-01-01T00:00:00Z
  static let signDate = Date(timeIntervalSince1970: 1_767_312_000)  // 2026-01-02T00:00:00Z
  private static let base64Line = 76

  private static let people: [String: [String: String]] = {
    let fixtures = try! fixture("pgp-fixtures.json")
    return try! fixtures["keys"]!.decode([String: [String: String]].self)
  }()

  /// key pairs for the fixture file's people, by id, made once per test run.
  static let keys: [String: PgpKeyPair] = people.mapValues { person in
    try! Pgp.generateKeyPair(address: person["address"]!, name: person["name"]!, date: keyDate)
  }

  /// a fixture person's address.
  static func address(_ id: String) -> String {
    people[id]!["address"]!
  }

  private static func armoredLines(_ armored: String) -> String {
    Pgp.crlfLines(armored).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func base64Lines(_ bytes: [UInt8]) -> String {
    let encoded = Array(Pgp.toBase64(bytes))
    let lines = stride(from: 0, to: encoded.count, by: base64Line).map { start in
      String(encoded[start..<min(start + base64Line, encoded.count)])
    }.joined(separator: MimeEncoding.crlf)
    return !encoded.isEmpty && encoded.count % base64Line == 0 ? lines + MimeEncoding.crlf : lines
  }

  private static func base64WithOnePad(_ armored: String) -> String {
    var marks = 0
    while true {
      let bytes = Array(
        "Hi\(String(repeating: "!", count: marks))\r\n\r\n\(armored)".utf8)
      if bytes.count % 3 == 2 { return base64Lines(bytes) }
      marks += 1
    }
  }

  private static func strings(_ value: JSONValue?) throws -> [String] {
    try #require(value).decode([String].self)
  }

  /// the bytes of the message a decrypt case describes, made with this run's keys.
  static func message(_ testCase: JSONValue) throws -> [UInt8] {
    if let viaMime = testCase["encryptMime"] {
      let encrypted = try Pgp.encryptMime(
        try #require(viaMime["mime"]?.stringValue),
        encryptionKeys: try strings(viaMime["to"]).map { id in keys[id]!.publicKey },
        signingKey: keys[try #require(viaMime["signer"]?.stringValue)]!.privateKey,
        boundary: try #require(viaMime["boundary"]?.stringValue), date: signDate)
      return Array(encrypted.utf8)
    }
    var raw = try #require(testCase["raw"]?.stringValue)
    if let pgp = testCase["pgp"] {
      var data = try #require(pgp["data"]?.stringValue)
      if let signature = pgp["signature"] {
        let by = try #require(signature["by"]?.stringValue)
        let over = try #require(signature["over"]?.stringValue)
        let detached = try Pgp.detachedSignature(
          Array(over.utf8), signingKey: keys[by]!.privateKey, date: signDate)
        data = data.replacingOccurrences(of: "{{signature}}", with: armoredLines(detached))
      }
      let encrypted = try Pgp.encryptAndSign(
        Array(data.utf8), encryptionKeys: try strings(pgp["to"]).map { id in keys[id]!.publicKey },
        signingKeys: try strings(pgp["signers"]).map { id in keys[id]!.privateKey },
        text: pgp["format"]?.stringValue == "text", date: signDate)
      let armored = armoredLines(encrypted)
      raw =
        raw
        .replacingOccurrences(of: "{{pgp}}", with: armored)
        .replacingOccurrences(
          of: "{{pgp:qp}}", with: armored.replacingOccurrences(of: "=", with: "=3D")
        )
        .replacingOccurrences(of: "{{pgp:base64}}", with: base64WithOnePad(armored))
    }
    return Array(raw.utf8)
  }
}
