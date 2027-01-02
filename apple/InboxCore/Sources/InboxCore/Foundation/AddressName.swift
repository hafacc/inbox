import Foundation

/// the names in `shared/address/reserved-names.json`, by kind.
struct ReservedNamesData: Sendable, Hashable, Decodable {
  /// role addresses mail systems expect.
  let roles: [String]
  /// the subdomains of hafa.cc.
  let subdomains: [String]
  /// the apps on hafa.cc.
  let apps: [String]
}

/// why a name can't be claimed.
public enum NameProblem: String, Sendable, Hashable, Codable {
  /// too short or too long.
  case length
  /// a character other than `a-z`, `0-9`, `.` and `-`.
  case characters
  /// starts or ends with something other than a letter or digit.
  case edges
  /// two dots or hyphens in a row.
  case punctuation
  /// a reserved name.
  case reserved
}

/// why a claim was refused: the server's `details.reason`.
public enum ClaimReason: String, Sendable, Hashable, Codable, CaseIterable {
  /// too short or too long.
  case length
  /// a character other than `a-z`, `0-9`, `.` and `-`.
  case characters
  /// starts or ends with something other than a letter or digit.
  case edges
  /// two dots or hyphens in a row.
  case punctuation
  /// a reserved name.
  case reserved
  /// someone else has it.
  case taken
  /// the account already has an address.
  case hasAddress = "has-address"
  /// the account had an address, and may only take that one back.
  case hadAddress = "had-address"
  /// gmail access is missing.
  case noGmail = "no-gmail"
  /// the account's address is being released.
  case releasing
  /// addresses aren't set up on the server.
  case notConfigured = "not-configured"
  /// the account has no address.
  case noAddress = "no-address"
}

/// a checked name, or why it was refused.
public enum NameCheck: Sendable, Hashable {
  /// the name passed, normalized.
  case ok(name: String)
  /// the name was refused.
  case refused(problem: NameProblem)
}

/// the @hafa.cc name rules and the wording for each refusal (`shared/src/address-name.ts`).
public enum AddressName {
  /// domain users claim addresses on.
  public static let addressDomain = "hafa.cc"

  private static let nameMinLength = 2
  private static let nameMaxLength = 32

  /// names nobody can claim, from `shared/address/reserved-names.json`.
  ///
  /// role addresses mail systems expect, the subdomains of hafa.cc, and the apps on it. A name is
  /// also refused when it matches one of these with its dots and hyphens removed.
  public static let reservedNames: Set<String> = {
    let names = GeneratedReservedNames.names
    return Set(names.roles + names.subdomains + names.apps)
  }()

  /// check a requested name and return it normalized.
  ///
  /// The input is trimmed and lowercased, and a trailing `@hafa.cc` is dropped. A name is 2–32 of
  /// `a-z`, `0-9`, `.` and `-`, starts and ends with a letter or digit, has no two dots or hyphens
  /// in a row, and is not in ``reservedNames``, with or without its dots and hyphens.
  public static func checkName(_ input: String) -> NameCheck {
    var name = JavaScriptText.trim(input).lowercased()
    let suffix = "@\(addressDomain)"
    if JavaScriptText.endsWith(name, suffix) {
      name = JavaScriptText.string(name.utf16.dropLast(suffix.utf16.count))
    }
    let length = name.utf16.count
    let units = Array(name.utf16)
    func allowed(_ unit: UInt16) -> Bool {
      (0x61...0x7A).contains(unit) || (0x30...0x39).contains(unit)
    }
    let punctuation: Set<UInt16> = [0x2E, 0x2D]
    if length < nameMinLength || length > nameMaxLength {
      return .refused(problem: .length)
    } else if !units.allSatisfy({ unit in allowed(unit) || punctuation.contains(unit) }) {
      return .refused(problem: .characters)
    } else if !allowed(units[0]) || !allowed(units[units.count - 1]) {
      return .refused(problem: .edges)
    } else if zip(units, units.dropFirst()).contains(where: { first, second in
      punctuation.contains(first) && punctuation.contains(second)
    }) {
      return .refused(problem: .punctuation)
    } else if reservedNames.contains(name)
      || reservedNames.contains(JavaScriptText.string(units.filter(allowed)))
    {
      return .refused(problem: .reserved)
    } else {
      return .ok(name: name)
    }
  }

  /// the full address for a name.
  public static func addressOf(_ name: String) -> String {
    "\(name)@\(addressDomain)"
  }

  /// the local part of an address: everything before its last `@`.
  public static func nameOf(_ address: String) -> String {
    if let atSign = address.utf16.lastIndex(of: UInt16(UInt8(ascii: "@"))) {
      JavaScriptText.string(address.utf16[..<atSign])
    } else {
      address
    }
  }

  /// what to show for each refusal.
  public static func reasonText(_ reason: ClaimReason) -> String {
    switch reason {
    case .length: "Use 2 to 32 characters."
    case .characters: "Use letters, digits, dots and hyphens."
    case .edges: "Start and end with a letter or digit."
    case .punctuation: "Don't put dots or hyphens next to each other."
    case .reserved: "That name is reserved."
    case .taken: "That name is taken."
    case .hasAddress: "You already have an address."
    case .hadAddress: "Your account already had an address — you can only take that one back."
    case .noGmail: "Sign in again to set up an address."
    case .releasing: "Try again in a moment."
    case .notConfigured: "@hafa.cc addresses aren't available yet."
    case .noAddress: "You don't have an address anymore."
    }
  }

  /// whether a string is one of the server's refusal reasons.
  public static func isClaimReason(_ reason: String?) -> Bool {
    reason.flatMap(ClaimReason.init(rawValue:)) != nil
  }

  /// what to show for a refusal's `details.reason`, naming the old address (`details.address`)
  /// for `had-address`; nil when the reason isn't one the server sends.
  public static func reasonText(_ reason: String?, address: String?) -> String? {
    guard let claimReason = reason.flatMap(ClaimReason.init(rawValue:)) else { return nil }
    if claimReason == .hadAddress, let address {
      return "Your account already had \(address) — you can only take that one back."
    } else {
      return reasonText(claimReason)
    }
  }
}
