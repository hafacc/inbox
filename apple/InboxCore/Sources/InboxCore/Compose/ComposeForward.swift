import Foundation

/// a forward's body, as Android core's `forwardDraft`: the original quoted under a "Forwarded
/// message" header.
public enum ComposeForward {
  private static func named(_ mailbox: Mailbox) -> String {
    mailbox.name.isEmpty ? mailbox.email : "\(mailbox.name) <\(mailbox.email)>"
  }

  /// the body a forward of a message starts with: two empty lines to type in, then the header
  /// (its sender `from`, `date` in epoch milliseconds shown in `timeZone`, `subject`, `to` and
  /// `cc`) and the original's `text`, quoted.
  public static func forwardMarkdown(
    from: Mailbox, date: Int64, subject: String, to: [Mailbox], cc: [Mailbox], text: String,
    timeZone: TimeZone = .current
  ) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "EEE, MMM d, yyyy 'at' HH:mm"
    var header = [
      "---------- Forwarded message ---------",
      "From: \(named(from))",
      "Date: \(formatter.string(from: Date(timeIntervalSince1970: Double(date) / 1000)))",
      "Subject: \(subject)",
    ]
    if !to.isEmpty { header.append("To: \(to.map(named).joined(separator: ", "))") }
    if !cc.isEmpty { header.append("Cc: \(cc.map(named).joined(separator: ", "))") }
    var body = MimeEncoding.normalizeNewlines(text)
    while body.last?.isWhitespace == true { body.removeLast() }
    let quoted = body.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      line.isEmpty ? ">" : "> \(line)"
    }
    return "\n\n" + header.joined(separator: "\n") + "\n\n" + quoted.joined(separator: "\n")
  }
}
