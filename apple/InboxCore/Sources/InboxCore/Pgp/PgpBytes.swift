import Foundation

/// encrypted mail (OpenPGP), as `shared/src/pgp` and Android's `core/pgp` have it
/// (docs/pgp-contract.md).
///
/// keys, sealing the private key, the recovery phrase, finding recipients' keys, Autocrypt,
/// PGP/MIME with protected headers, reading encrypted mail and splitting a send with Bcc. The
/// crypto runs in GopenPGP (`InboxCore/PGP`, released by pgp-release) and CryptoKit.
public enum Pgp {}

/// a value given to the OpenPGP rules that they can't use: not base64, not a key, a locked key.
public struct PgpInputError: Error, Sendable, Hashable, CustomStringConvertible {
  /// what was wrong.
  public let description: String

  /// an error saying what was wrong.
  public init(_ description: String) {
    self.description = description
  }
}

extension Pgp {
  private static let base64Alphabet = Set(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".unicodeScalars)

  /// standard base64 with padding.
  public static func toBase64(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString()
  }

  private static func decodePadded(_ unpadded: String) -> [UInt8]? {
    let padding = String(repeating: "=", count: (4 - unpadded.count % 4) % 4)
    return Data(base64Encoded: unpadded + padding).map { data in [UInt8](data) }
  }

  /// bytes from base64 or base64url, padded or not; whitespace is ignored.
  ///
  /// Throws on anything else.
  public static func fromBase64(_ text: String) throws(PgpInputError) -> [UInt8] {
    var scalars = String.UnicodeScalarView()
    for scalar in text.unicodeScalars where !scalar.properties.isWhitespace {
      scalars.append(scalar == "-" ? "+" : scalar == "_" ? "/" : scalar)
    }
    var standard = String(scalars)
    while standard.hasSuffix("=") { standard.removeLast() }
    guard standard.unicodeScalars.allSatisfy(base64Alphabet.contains), standard.count % 4 != 1,
      let bytes = decodePadded(standard)
    else { throw PgpInputError("not base64") }
    return bytes
  }

  /// URL-safe base64 without padding (WebAuthn's encoding).
  public static func toBase64Url(_ bytes: [UInt8]) -> String {
    MimeEncoding.base64Url(bytes)
  }

  /// lower-case hex.
  public static func toHex(_ bytes: [UInt8]) -> String {
    bytes.map { byte in String(format: "%02x", byte) }.joined()
  }

  /// bytes from hex, or nil when it isn't an even run of hex digits.
  public static func fromHex(_ text: String) -> [UInt8]? {
    let digits = Array(text.utf8)
    guard digits.count % 2 == 0 else { return nil }
    var bytes: [UInt8] = []
    for index in stride(from: 0, to: digits.count, by: 2) {
      guard let byte = UInt8(String(decoding: digits[index...index + 1], as: UTF8.self), radix: 16)
      else { return nil }
      bytes.append(byte)
    }
    return bytes
  }

  /// a "binary string": one character per byte (Latin-1), so MIME text round-trips byte for byte.
  public static func bytesToBinary<Bytes: Sequence<UInt8>>(_ bytes: Bytes) -> String {
    String(String.UnicodeScalarView(bytes.map { byte in Unicode.Scalar(byte) }))
  }

  /// bytes from a binary string; nil when a character is above U+00FF.
  public static func binaryToBytes(_ binary: String) -> [UInt8]? {
    var bytes: [UInt8] = []
    for scalar in binary.unicodeScalars {
      guard scalar.value <= 0xFF else { return nil }
      bytes.append(UInt8(scalar.value))
    }
    return bytes
  }

  /// fresh random bytes from the system's secure generator.
  public static func randomBytes(_ count: Int) -> [UInt8] {
    var generator = SystemRandomNumberGenerator()
    return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
  }

  /// percent-encoding as JavaScript's `encodeURIComponent`: everything but `A-Z a-z 0-9 - _ . !
  /// ~ * ' ( )`.
  public static func encodeUriComponent(_ value: String) -> String {
    let kept = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()".utf8)
    var out = ""
    for byte in value.utf8 {
      if kept.contains(byte) {
        out.unicodeScalars.append(Unicode.Scalar(byte))
      } else {
        out += String(format: "%%%02X", byte)
      }
    }
    return out
  }

  /// Base64 body text decoded leniently, as mail readers do: other characters dropped, missing
  /// padding allowed.
  static func lenientBase64(_ text: String) -> [UInt8] {
    var clean = String(
      String.UnicodeScalarView(text.unicodeScalars.filter(base64Alphabet.contains)))
    // a lone trailing character carries no whole byte.
    if clean.count % 4 == 1 { clean.removeLast() }
    return decodePadded(clean) ?? []
  }

  /// Base64 as JavaScript's `atob` reads it (padding optional), or nil where `atob` throws.
  static func atobBytes(_ text: String) -> [UInt8]? {
    var clean = String(
      String.UnicodeScalarView(
        text.unicodeScalars.filter { scalar in !"\t\n\u{0C}\r ".unicodeScalars.contains(scalar) }))
    if clean.count % 4 == 0 {
      for _ in 0..<2 where clean.hasSuffix("=") { clean.removeLast() }
    }
    if clean.count % 4 != 1, clean.unicodeScalars.allSatisfy(base64Alphabet.contains) {
      return decodePadded(clean)
    } else {
      return nil
    }
  }
}
