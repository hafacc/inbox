import CryptoKit
import Foundation

/// an address split at its last `@`; the domain lower-cased.
public struct AddressParts: Sendable, Hashable {
  /// the part before the `@`.
  public let local: String
  /// the domain, lower-cased.
  public let domain: String
}

/// where WKD keeps an address's key: the advanced method first, then the direct one.
public struct WkdUrls: Sendable, Hashable {
  /// `https://openpgpkey.<domain>/.well-known/openpgpkey/<domain>/hu/<hash>?l=<local>`.
  public let advanced: String
  /// `https://<domain>/.well-known/openpgpkey/hu/<hash>?l=<local>`.
  public let direct: String

  /// make the pair of URLs.
  public init(advanced: String, direct: String) {
    self.advanced = advanced
    self.direct = direct
  }
}

// WKD addressing; a port of shared/src/pgp/wkd.ts.
extension Pgp {
  /// z-base-32 alphabet (RFC 6189 §5.1.6), as WKD uses it.
  public static let zbase32Alphabet = Array("ybndrfg8ejkmcpqxot1uwisza345h769")

  /// z-base-32 of bytes, most significant bit first, no padding.
  public static func zbase32(_ bytes: [UInt8]) -> String {
    var out = ""
    var buffer = 0
    var bits = 0
    for byte in bytes {
      buffer = buffer << 8 | Int(byte)
      bits += 8
      while bits >= 5 {
        out.append(zbase32Alphabet[(buffer >> (bits - 5)) & 31])
        bits -= 5
      }
      buffer &= (1 << bits) - 1
    }
    if bits > 0 { out.append(zbase32Alphabet[(buffer << (5 - bits)) & 31]) }
    return out
  }

  /// split an address at its last `@`; throws when it has none.
  public static func splitAddress(_ address: String) throws(PgpInputError) -> AddressParts {
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let at = trimmed.lastIndex(of: "@"), at != trimmed.startIndex,
      trimmed.index(after: at) != trimmed.endIndex
    else { throw PgpInputError("not an address") }
    return AddressParts(
      local: String(trimmed[..<at]), domain: trimmed[trimmed.index(after: at)...].lowercased())
  }

  /// WKD's hashed local part: z-base-32 of SHA-1 of the local part with ASCII letters
  /// lower-cased.
  public static func wkdHash(_ localPart: String) -> String {
    let lowered = localPart.utf8.map { byte in
      (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }
    return zbase32([UInt8](Insecure.SHA1.hash(data: lowered)))
  }

  /// the two WKD URLs for an address (draft-koch-openpgp-webkey-service §3.1).
  public static func wkdUrls(_ address: String) throws(PgpInputError) -> WkdUrls {
    let parts = try splitAddress(address)
    let hash = wkdHash(parts.local)
    let query = "?l=\(encodeUriComponent(parts.local))"
    return WkdUrls(
      advanced:
        "https://openpgpkey.\(parts.domain)/.well-known/openpgpkey/\(parts.domain)/hu/\(hash)\(query)",
      direct: "https://\(parts.domain)/.well-known/openpgpkey/hu/\(hash)\(query)")
  }
}
