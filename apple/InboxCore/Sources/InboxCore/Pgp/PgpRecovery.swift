import Foundation

/// Argon2id settings stored beside each recovery-sealed key, so they can change later.
public struct RecoveryKdf: Sendable, Hashable, Codable {
  /// always `argon2id` (version 0x13).
  public let name: String
  /// memory in KiB.
  public let memoryKiB: Int
  /// passes over memory.
  public let iterations: Int
  /// lanes.
  public let parallelism: Int

  /// make settings from their fields.
  public init(name: String, memoryKiB: Int, iterations: Int, parallelism: Int) {
    self.name = name
    self.memoryKiB = memoryKiB
    self.iterations = iterations
    self.parallelism = parallelism
  }
}

/// `users/{uid}.pgp.recoverySealed`.
public struct RecoverySealed: Sendable, Hashable, Codable {
  /// Argon2id salt, base64.
  public let salt: String
  /// the private key sealed with the Argon2id output (``Pgp/seal(_:_:iv:)``).
  public let sealedPrivateKey: String
  /// the Argon2id settings used.
  public let kdf: RecoveryKdf

  /// make a recovery seal from its fields.
  public init(salt: String, sealedPrivateKey: String, kdf: RecoveryKdf) {
    self.salt = salt
    self.sealedPrivateKey = sealedPrivateKey
    self.kdf = kdf
  }
}

/// a typed phrase checked against the wordlist.
public struct ParsedPhrase: Sendable, Hashable {
  /// the words, lower-cased, in order.
  public let words: [String]
  /// positions of words not in the list.
  public let unknown: [Int]
  /// the phrase as Argon2id takes it, when it has ``Pgp/phraseWords`` known words; else nil.
  public let normalized: String?

  /// make a parsed phrase from its fields.
  public init(words: [String], unknown: [Int], normalized: String?) {
    self.words = words
    self.unknown = unknown
    self.normalized = normalized
  }
}

// recovery phrases; a port of shared/src/pgp/recovery.ts.
extension Pgp {
  /// words in a recovery phrase: 8 × log2(7776) ≈ 103.4 bits.
  public static let phraseWords = 8
  /// salt length in bytes for new recovery seals.
  public static let recoverySaltLength = 16
  /// settings for new recovery seals: 64 MiB, 3 passes, 1 lane, 32-byte output (RFC 9106's
  /// second recommended option).
  public static let recoveryKdf = RecoveryKdf(
    name: "argon2id", memoryKiB: 65_536, iterations: 3, parallelism: 1)

  /// the EFF large wordlist (`shared/wordlists/eff_large_wordlist.txt`), in order.
  public static var effLargeWordlist: [String] { GeneratedEffWordlist.words }

  private static let wordSet = Set(GeneratedEffWordlist.words)

  /// turn random bytes into phrase words.
  ///
  /// each 2 bytes, big-endian, give a number below 65,536; numbers ≥ 62,208 (8 × 7,776) are skipped
  /// so every word is equally likely, the rest pick word `number % 7776`. Returns the first `count`
  /// words; throws when the bytes run out first.
  public static func wordsFromBytes(_ bytes: [UInt8], count: Int = phraseWords)
    throws(PgpInputError) -> [String]
  {
    let list = GeneratedEffWordlist.words
    let acceptLimit = 65_536 / list.count * list.count
    var words: [String] = []
    var index = 0
    while index + 1 < bytes.count && words.count < count {
      let value = Int(bytes[index]) << 8 | Int(bytes[index + 1])
      if value < acceptLimit { words.append(list[value % list.count]) }
      index += 2
    }
    guard words.count >= count else { throw PgpInputError("not enough random bytes") }
    return words
  }

  /// a fresh recovery phrase: ``phraseWords`` words joined by single spaces.
  public static func generatePhrase() -> String {
    while true {
      // too many skipped numbers in a draw (about 1 in 10^6) throws; draw again.
      if let words = try? wordsFromBytes(randomBytes(4 * phraseWords)) {
        return words.joined(separator: " ")
      }
    }
  }

  /// read a typed phrase: split on whitespace (not hyphens, which some words have), lower-case.
  public static func parsePhrase(_ text: String) -> ParsedPhrase {
    let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    let unknown = words.indices.filter { index in !wordSet.contains(words[index]) }
    let normalized =
      unknown.isEmpty && words.count == phraseWords ? words.joined(separator: " ") : nil
    return ParsedPhrase(words: words, unknown: unknown, normalized: normalized)
  }

  /// Argon2id of a normalized phrase (UTF-8) with a salt: the 32-byte sealing secret.
  public static func recoverySecret(
    _ normalizedPhrase: String, salt: [UInt8], kdf: RecoveryKdf = recoveryKdf
  ) throws(PgpInputError) -> [UInt8] {
    guard kdf.name == "argon2id" else { throw PgpInputError("unknown KDF \(kdf.name)") }
    return PgpNative.argon2id(
      password: Array(normalizedPhrase.utf8), salt: salt, memoryKiB: kdf.memoryKiB,
      iterations: kdf.iterations, parallelism: kdf.parallelism)
  }

  private static func normalized(_ phrase: String) throws(PgpInputError) -> String {
    guard let normalized = parsePhrase(phrase).normalized else {
      throw PgpInputError("not a recovery phrase")
    }
    return normalized
  }

  /// seal a private key under a recovery phrase (normalized or as typed).
  ///
  /// `salt` is for tests only.
  public static func sealWithPhrase(
    _ phrase: String, privateKey: String, salt: [UInt8] = randomBytes(recoverySaltLength),
    kdf: RecoveryKdf = recoveryKdf
  ) throws -> RecoverySealed {
    let secret = try recoverySecret(try normalized(phrase), salt: salt, kdf: kdf)
    return RecoverySealed(
      salt: toBase64(salt), sealedPrivateKey: try seal(secret, privateKey), kdf: kdf)
  }

  /// open a recovery seal with a phrase; throws ``SealError`` for a wrong phrase.
  public static func unsealWithPhrase(_ phrase: String, sealed: RecoverySealed) throws -> String {
    let secret = try recoverySecret(
      try normalized(phrase), salt: try fromBase64(sealed.salt), kdf: sealed.kdf)
    return try unseal(secret, sealed.sealedPrivateKey)
  }
}
