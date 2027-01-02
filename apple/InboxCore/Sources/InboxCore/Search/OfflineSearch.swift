import Foundation

/// the words of free text a search looks for, lower-cased: phrases kept whole.
public struct FreeTerms: Sendable, Hashable, Codable {
  /// words and phrases that must appear.
  public let include: [String]
  /// words and phrases (`-word`, `-"a phrase"`) that must not.
  public let exclude: [String]

  /// make terms.
  public init(include: [String], exclude: [String]) {
    self.include = include
    self.exclude = exclude
  }
}

/// a person on a thread.
public struct SearchPerson: Sendable, Hashable, Codable {
  /// display name, empty when none.
  public let name: String
  /// address.
  public let email: String

  /// make a person.
  public init(name: String, email: String) {
    self.name = name
    self.email = email
  }
}

/// what the device keeps of an opened thread, lower-cased with runs of spaces made one.
public struct SavedText: Sendable, Hashable, Codable {
  /// every message's To, Cc and Bcc names and addresses.
  public let recipients: String
  /// subjects, addresses and body text of every message.
  public let text: String
  /// whether any message has an attachment.
  public let attachment: Bool

  /// make saved text.
  public init(recipients: String, text: String, attachment: Bool) {
    self.recipients = recipients
    self.text = text
    self.attachment = attachment
  }
}

/// what offline search reads of a thread.
public struct OfflineThread: Sendable, Hashable, Codable {
  /// the thread's subject.
  public let subject: String
  /// gmail's snippet of its newest message.
  public let snippet: String
  /// who wrote its messages.
  public let senders: [SearchPerson]
  /// its Gmail label ids.
  public let labelIds: [String]
  /// whether any message is unread.
  public let unread: Bool
  /// the thread's messages, when it was opened on this device.
  public let saved: SavedText?

  /// make a thread.
  public init(
    subject: String, snippet: String, senders: [SearchPerson], labelIds: [String], unread: Bool,
    saved: SavedText?
  ) {
    self.subject = subject
    self.snippet = snippet
    self.senders = senders
    self.labelIds = labelIds
    self.unread = unread
    self.saved = saved
  }
}

/// searching the mail saved on the device (`shared/src/offline-search.ts`), for when Gmail can't
/// be reached: the free text's words and the chips the device can answer.
public enum OfflineSearch {
  private static func isTermScalar(_ scalar: Unicode.Scalar) -> Bool {
    !JavaScriptText.isWhitespace(scalar) && !"\"(){}".unicodeScalars.contains(scalar)
  }

  /// words of free text: `-word` excluded, quotes kept as phrases, `OR`/`AND` and brackets
  /// dropped.
  public static func freeTerms(_ free: String) -> FreeTerms {
    let scalars = Array(free.unicodeScalars)
    var include: [String] = []
    var exclude: [String] = []
    let add = { (negated: Bool, raw: [Unicode.Scalar]) in
      let term = JavaScriptText.trim(
        JavaScriptText.collapseWhitespace(
          String(String.UnicodeScalarView(raw)).lowercased()))
      if term.isEmpty || term == "or" || term == "and" { return }
      if negated {
        exclude.append(term)
      } else {
        include.append(term)
      }
    }
    let closingQuote = { (from: Int) in
      scalars[from...].firstIndex(of: "\"")
    }
    var index = 0
    while index < scalars.count {
      let minus = scalars[index] == "-" ? 1 : 0
      let quoteAt = index + minus
      if quoteAt < scalars.count, scalars[quoteAt] == "\"", let close = closingQuote(quoteAt + 1) {
        add(minus == 1, Array(scalars[(quoteAt + 1)..<close]))
        index = close + 1
        continue
      }
      var start = index
      var negated = false
      if minus == 1, index + 1 < scalars.count, isTermScalar(scalars[index + 1]) {
        start = index + 1
        negated = true
      } else if !isTermScalar(scalars[index]) {
        index += 1
        continue
      }
      var end = start
      while end < scalars.count, isTermScalar(scalars[end]) { end += 1 }
      add(negated, Array(scalars[start..<end]))
      index = end
    }
    return FreeTerms(include: include, exclude: exclude)
  }

  /// text for ``SavedText``: lower-cased, with runs of spaces made one.
  public static func savedSearchText(_ parts: [String]) -> String {
    JavaScriptText.collapseWhitespace(parts.joined(separator: "\n")).lowercased()
  }

  private static let inLabels: [String: String] = [
    "inbox": "INBOX",
    "sent": "SENT",
    "drafts": "DRAFT",
    "spam": "SPAM",
    "trash": "TRASH",
    "starred": "STARRED",
  ]

  private static func chipHolds(
    _ chip: SearchChip, thread: OfflineThread, labels: [NamedLabel]
  ) -> Bool? {
    let value = chip.value.lowercased()
    switch chip.operator {
    case "from":
      return thread.senders.contains { person in
        SearchText.includes(person.name.lowercased(), value)
          || SearchText.includes(person.email.lowercased(), value)
      }
    case "to", "cc", "bcc", "deliveredto":
      return thread.saved.map { saved in SearchText.includes(saved.recipients, value) }
    case "subject":
      return SearchText.includes(thread.subject.lowercased(), value)
    case "label":
      let label = labels.first { candidate in Search.labelQueryValue(candidate.name) == value }
      return label.map { label in thread.labelIds.contains(label.id) } ?? false
    case "in":
      if value == "anywhere" {
        return true
      } else if value == "inbox" && chip.negated {
        // a snoozed thread is out of the inbox though it keeps INBOX; the list's filter knows.
        return nil
      } else {
        return inLabels[value].map(thread.labelIds.contains)
      }
    case "is":
      switch value {
      case "unread": return thread.unread
      case "read": return !thread.unread
      case "starred", "pinned": return thread.labelIds.contains("STARRED")
      case "done": return !thread.labelIds.contains("INBOX")
      case "important": return thread.labelIds.contains("IMPORTANT")
      default: return nil
      }
    case "has":
      if value == "attachment", let saved = thread.saved {
        return saved.attachment
      } else {
        return nil
      }
    default:
      return nil
    }
  }

  /// whether a saved thread matches a search.
  ///
  /// Each included term appears in its subject, snippet, senders or saved messages, no excluded
  /// one does, and every chip the device can answer holds (our own chips, like `is:snoozed`, are
  /// left to the caller).
  public static func matchesOffline(
    _ thread: OfflineThread, chips: [SearchChip], terms: FreeTerms, labels: [NamedLabel]
  ) -> Bool {
    let own = savedSearchText(
      [thread.subject, thread.snippet]
        + thread.senders.map { person in "\(person.name) \(person.email)" })
    let holds = { (term: String) in
      SearchText.includes(own, term)
        || (thread.saved.map { saved in SearchText.includes(saved.text, term) } ?? false)
    }
    if !terms.include.allSatisfy(holds) || terms.exclude.contains(where: holds) {
      return false
    } else {
      return chips.filter { chip in !Search.isLocalChip(chip) }
        .allSatisfy { chip in
          if let answer = chipHolds(chip, thread: thread, labels: labels) {
            return answer != chip.negated
          } else {
            return true
          }
        }
    }
  }
}
