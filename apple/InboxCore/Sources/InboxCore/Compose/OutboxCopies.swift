import Foundation

/// the outbox docs of one send: an encrypted send with Bcc recipients writes its first message's
/// doc `{id}` and one doc per Bcc copy, `{id}-bcc-{n}` (`shared/src/outbox-copies.ts`, with
/// `shared/testdata/outbox-copy-fixtures.json`).
public enum OutboxCopies {
  // a copy's id: the send's id, `-bcc-`, and its number.
  private static let copyId = ComposePattern("^([^\\n\\r\\x{2028}\\x{2029}]+)-bcc-([1-9][0-9]*)\\z")

  /// the outbox doc id of a split send's copy number `copy` (from 1).
  public static func copyOutboxId(_ baseId: String, copy: Int) -> String {
    "\(baseId)-bcc-\(copy)"
  }

  /// a Bcc copy's number, or nil for a send's first doc.
  public static func copyNumber(_ id: String) -> Int? {
    copyId.firstMatch(id)?.group(2).flatMap { digits in Int(digits) }
  }

  /// whether an outbox doc id is a Bcc copy's.
  public static func isCopyId(_ id: String) -> Bool {
    copyId.test(id)
  }

  /// the id of the send a doc belongs to: its own, or the first message's for a copy.
  public static func baseOutboxId(_ id: String) -> String {
    copyId.firstMatch(id)?.group(1) ?? id
  }

  /// the docs of one send, in the order given: the first message's and its copies'.
  public static func sendGroup<Doc>(_ docs: [Doc], baseId: String, id: (Doc) -> String) -> [Doc] {
    docs.filter { doc in baseOutboxId(id(doc)) == baseId }
  }

  /// `count` copy numbers not used by any doc of the send yet, ascending.
  public static func nextCopyNumbers(_ ids: [String], baseId: String, count: Int) -> [Int] {
    var highest = 0
    for id in ids where baseOutboxId(id) == baseId {
      if let copy = copyNumber(id), copy > highest { highest = copy }
    }
    return (0..<max(0, count)).map { index in highest + index + 1 }
  }

  /// a Bcc copy of a split send: its outbox doc id and its draft's outer Bcc.
  public struct CopyRecipients: Sendable, Hashable {
    /// the copy's outbox doc id, `{id}-bcc-{n}`.
    public let id: String
    /// its draft's outer `Bcc`.
    public let bcc: [Mailbox]

    /// make a copy's recipients from its doc id and Bcc.
    public init(id: String, bcc: [Mailbox]) {
      self.id = id
      self.bcc = bcc
    }
  }

  /// the Bcc list a split send's draft gets back when the send is canceled: the draft's own Bcc
  /// (`draftBcc`; an only-Bcc send's first message names its recipient), then each copy's
  /// recipients in copy order, each address once.
  public static func restoredBcc(_ draftBcc: [Mailbox], _ copies: [CopyRecipients]) -> [Mailbox] {
    let ordered = copies.enumerated().sorted { first, second in
      let firstNumber = copyNumber(first.element.id) ?? 0
      let secondNumber = copyNumber(second.element.id) ?? 0
      return firstNumber != secondNumber ? firstNumber < secondNumber : first.offset < second.offset
    }
    var seen: Set<String> = []
    var result: [Mailbox] = []
    for mailbox in draftBcc + ordered.flatMap({ $0.element.bcc }) {
      if seen.insert(PlainAddress.addressKey(mailbox.email)).inserted { result.append(mailbox) }
    }
    return result
  }

  // fields after which a new Bcc field goes.
  private static let addressFields: Set<String> = ["from", "to", "cc"]

  /// `message` (MIME text) with its top-level `Bcc` field set to `bcc`, or removed when `bcc` is
  /// empty; the rest is kept as it is, so an encrypted draft gets its Bcc list back without being
  /// decrypted.
  ///
  /// The new field takes the old one's place, else follows the last From, To or Cc, else ends the
  /// header block, with the message's first line ending (CRLF when it has none).
  public static func withBccHeader(_ message: String, _ bcc: [Mailbox]) throws(InvalidAddressError)
    -> String
  {
    // scalars, not Characters: CRLF is one Character.
    let scalars = Array(message.unicodeScalars)
    func text(_ range: Range<Int>) -> String {
      var result = String.UnicodeScalarView()
      result.append(contentsOf: scalars[range])
      return String(result)
    }
    var headLines: [String] = []
    var newline: String?
    var restStart = 0
    var index = 0
    while index < scalars.count {
      guard let lineFeed = scalars[index...].firstIndex(of: "\n") else {
        headLines.append(text(index..<scalars.count))
        restStart = scalars.count
        break
      }
      let lineEnd = lineFeed > index && scalars[lineFeed - 1] == "\r" ? lineFeed - 1 : lineFeed
      if newline == nil { newline = text(lineEnd..<(lineFeed + 1)) }
      if lineEnd == index { break }
      headLines.append(text(index..<lineEnd))
      restStart = lineEnd
      index = lineFeed + 1
    }
    let rest = text(restStart..<scalars.count)
    var fields: [[String]] = []
    for line in headLines {
      if line.hasPrefix(" ") || line.hasPrefix("\t"), !fields.isEmpty {
        fields[fields.count - 1].append(line)
      } else {
        fields.append([line])
      }
    }
    func nameOf(_ field: [String]) -> String {
      let first = field.first ?? ""
      let name = first.firstIndex(of: ":").map { String(first[..<$0]) } ?? first
      return name.trimmingCharacters(in: .whitespaces).lowercased()
    }
    let old = fields.firstIndex { nameOf($0) == "bcc" }
    let after = fields.lastIndex { addressFields.contains(nameOf($0)) }
    let at = old ?? after.map { $0 + 1 } ?? fields.count
    var lines: [String] = []
    let header =
      bcc.isEmpty
      ? nil
      : MimeEncoding.foldHeader("Bcc", try ComposeAddress.formatAddressList(bcc))
        .replacingOccurrences(of: MimeEncoding.crlf, with: "\n").split(
          separator: "\n", omittingEmptySubsequences: false
        ).map(String.init)
    var placed = header == nil
    for (index, field) in fields.enumerated() where nameOf(field) != "bcc" {
      if index >= at, !placed, let header {
        lines += header
        placed = true
      }
      lines += field
    }
    if !placed, let header { lines += header }
    return lines.joined(separator: newline ?? MimeEncoding.crlf) + rest
  }
}
