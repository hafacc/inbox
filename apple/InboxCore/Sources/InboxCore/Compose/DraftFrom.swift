import Foundation

/// the address a draft was written from, kept in a header Gmail leaves alone
/// (`shared/src/compose/draft-from.ts`, fixtures in `draft-from-fixtures.json`).
///
/// gmail saves a draft from an address it can't send from (an @hafa.cc one not added to Gmail) as
/// from the account's own address, so the address it was written from rides along in
/// `X-Inbox-From`.
public enum DraftFrom {
  /// the header naming the address a draft was written from.
  public static let header = "X-Inbox-From"

  // the address in a `From` value: inside its last `<…>`, else the value itself.
  private static func fromAddress(_ value: String) -> String {
    if let open = value.range(of: "<", options: .backwards),
      let close = value.range(of: ">", options: .backwards), open.upperBound <= close.lowerBound
    {
      return JavaScriptText.trim(String(value[open.upperBound..<close.lowerBound]))
    } else {
      return JavaScriptText.trim(value)
    }
  }

  // whether an address is plain and on the @hafa.cc domain.
  private static func isOwnDomain(_ address: String) -> Bool {
    PlainAddress.isPlainAddress(address)
      && address.lowercased().hasSuffix("@\(AddressName.addressDomain)")
  }

  /// a message (CRLF text) as it is saved to Gmail as a draft: with a `X-Inbox-From` header
  /// naming its `From` address first when that is on @hafa.cc and the message has none, else
  /// unchanged.
  public static func withDraftFrom(_ mime: String) -> String {
    let head = mime.range(of: "\r\n\r\n").map { String(mime[..<$0.lowerBound]) } ?? mime
    var lines: [String] = []
    for line in head.components(separatedBy: "\r\n") {
      if let first = line.unicodeScalars.first, first == " " || first == "\t", !lines.isEmpty {
        lines[lines.count - 1] += " " + line.dropFirst()
      } else {
        lines.append(line)
      }
    }
    func named(_ name: String) -> [String] {
      lines.filter { $0.lowercased().hasPrefix(name.lowercased() + ":") }
    }
    let froms = named("From")
    guard froms.count == 1, named(header).isEmpty, let from = froms.first else { return mime }
    let address = fromAddress(String(from.dropFirst("From:".count)))
    return isOwnDomain(address) ? "\(header): \(address)\r\n" + mime : mime
  }

  /// the address a draft read back from Gmail was written from: its `X-Inbox-From` (`marked`)
  /// when that is one plain @hafa.cc address, else its `From` address (`from`).
  public static func draftFrom(_ from: String, marked: String?) -> String {
    let address = JavaScriptText.trim(marked ?? "")
    return isOwnDomain(address) ? address : from
  }
}
