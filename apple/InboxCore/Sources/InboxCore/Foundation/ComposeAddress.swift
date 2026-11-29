import Foundation

/// a person on a message: display name (may be empty) and address.
public struct Mailbox: Sendable, Hashable, Codable {
  /// display name, empty when none.
  public let name: String
  /// address.
  public let email: String

  /// make a mailbox from a name and an address.
  public init(name: String, email: String) {
    self.name = name
    self.email = email
  }
}

/// an address that can't be written into a header as it is.
public struct InvalidAddressError: Error, Sendable, Hashable, CustomStringConvertible {
  /// the address as given.
  public let address: String

  /// make an error for an address.
  public init(address: String) {
    self.address = address
  }

  /// the error's message.
  public var description: String {
    "Not a valid email address: \(JSONValue.string(address).jsonText)"
  }
}

extension JSONValue {
  fileprivate var jsonText: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    return (try? encoder.encode(self)).map { data in String(decoding: data, as: UTF8.self) } ?? ""
  }
}

/// address headers (`shared/src/compose/address.ts`).
public enum ComposeAddress {
  // RFC 5322 "specials" plus characters that would end or confuse a bare phrase.
  private static let phraseSpecials = Set("()<>[]:;@\\,.\"".unicodeScalars)

  /// what the user is told about an address that can't be sent to, or nil when `error` isn't
  /// about one (Android's core `addressProblem`).
  public static func addressProblem(_ error: any Error) -> String? {
    (error as? InvalidAddressError).map { invalid in addressProblemText(invalid.address) }
  }

  /// the first of `people` whose address can't be sent to, said for the user; nil when all can.
  public static func addressProblem(_ people: [Mailbox]) -> String? {
    people.first { person in !PlainAddress.isPlainAddress(JavaScriptText.trim(person.email)) }
      .map { person in addressProblemText(person.email) }
  }

  private static func addressProblemText(_ address: String) -> String {
    let trimmed = JavaScriptText.trim(address)
    return trimmed.isEmpty
      ? "One of the addresses is empty. Remove it and try again."
      : "\(trimmed) isn't a valid email address. Fix or remove it."
  }

  // `local@domain.tld`, as Android's core `EMAIL_RE`.
  private static let addressRun = #"[^@"# + ComposePattern.space + #"<>(),;:"]+"#
  private static let emailAddress = ComposePattern(
    "^\(addressRun)@\(addressRun)\\." + #"[^@"# + ComposePattern.space + #"<>(),;:".]+\z"#)

  /// whether text looks like a deliverable address (`local@domain.tld`), trimmed first: no
  /// whitespace (Unicode spaces too), `<`, `>`, `(`, `)`, `,`, `;`, `:` or `"`.
  public static func isEmailAddress(_ text: String) -> Bool {
    emailAddress.test(JavaScriptText.trim(text))
  }

  /// format one mailbox as it goes in an address header.
  ///
  /// - no name: `ana@example.com`
  /// - printable ASCII name of plain words: `Ana Lopez <ana@example.com>`
  /// - ASCII name with specials (`.`, `,`, `"`, `@`…): a quoted string,
  ///   `"Lopez, Ana" <ana@example.com>`, with `\` and `"` escaped by a backslash
  /// - any other name: RFC 2047 encoded words, `=?UTF-8?B?…?= <ana@example.com>`
  ///
  /// The address is trimmed, then must pass ``PlainAddress/isPlainAddress(_:)``, else this throws
  /// ``InvalidAddressError``.
  public static func formatMailbox(_ mailbox: Mailbox) throws(InvalidAddressError) -> String {
    let email = JavaScriptText.trim(mailbox.email)
    guard PlainAddress.isPlainAddress(email) else {
      throw InvalidAddressError(address: mailbox.email)
    }
    let name = JavaScriptText.trim(mailbox.name)
    if name.isEmpty {
      return email
    } else if !MimeEncoding.isPrintableAscii(name) || name.contains("=?") {
      return "\(MimeEncoding.encodedWords(name).joined(separator: " ")) <\(email)>"
    } else if name.unicodeScalars.contains(where: phraseSpecials.contains)
      || hasWhitespaceRun(name)
    {
      return "\(quotedString(name)) <\(email)>"
    } else {
      return "\(name) <\(email)>"
    }
  }

  private static func hasWhitespaceRun(_ text: String) -> Bool {
    var previous = false
    for scalar in text.unicodeScalars {
      let space = JavaScriptText.isWhitespace(scalar)
      if space && previous { return true }
      previous = space
    }
    return false
  }

  /// quote text as an RFC 5322 quoted string, with `\` and `"` escaped by a backslash.
  public static func quotedString(_ text: String) -> String {
    var quoted = "\""
    for scalar in text.unicodeScalars {
      if scalar == "\\" || scalar == "\"" { quoted += "\\" }
      quoted.unicodeScalars.append(scalar)
    }
    return quoted + "\""
  }

  /// format mailboxes as an address header value, joined by `, `.
  public static func formatAddressList(_ mailboxes: [Mailbox]) throws(InvalidAddressError)
    -> String
  {
    var formatted: [String] = []
    for mailbox in mailboxes { formatted.append(try formatMailbox(mailbox)) }
    return formatted.joined(separator: ", ")
  }
}
