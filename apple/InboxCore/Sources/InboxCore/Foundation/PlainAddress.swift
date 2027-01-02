import Foundation

/// plain address checks (`shared/src/compose/plain-address.ts`).
public enum PlainAddress {
  /// whether text is one plain address (`local@domain`), safe to write into a header or a
  /// `mailto:`: exactly one `@` with something on each side, and no whitespace, control
  /// characters, `,`, `;`, `<` or `>`.
  public static func isPlainAddress(_ email: String) -> Bool {
    let units = Array(email.utf16)
    let atSign = UInt16(UInt8(ascii: "@"))
    if let first = units.firstIndex(of: atSign), let last = units.lastIndex(of: atSign) {
      let forbidden: Set<UInt16> = [0x2C, 0x3B, 0x3C, 0x3E, 0x7F]
      return first > 0 && first == last && first < units.count - 1
        && !units.contains { unit in
          unit < 0x20 || forbidden.contains(unit) || JavaScriptText.isWhitespace(UInt32(unit))
        }
    } else {
      return false
    }
  }

  /// an address in the form used to compare two: trimmed and lower-cased.
  public static func addressKey(_ email: String) -> String {
    JavaScriptText.trim(email).lowercased()
  }
}
