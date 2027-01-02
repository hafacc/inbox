import Foundation

/// which People API list a contact came from: a saved contact or someone the user has mailed.
public enum ContactSource: String, Sendable, Hashable, Codable, CaseIterable {
  /// a saved contact.
  case connections
  /// someone the user has mailed.
  case other
}

/// one address of one person, as autocomplete offers it.
public struct BookEntry: Sendable, Hashable, Codable {
  /// display name, or empty.
  public let name: String
  /// address.
  public let email: String
  /// photo URL, or nil.
  public let photo: String?
  /// saved contact or someone the user has mailed.
  public let source: ContactSource

  /// make an entry from its fields.
  public init(name: String, email: String, photo: String?, source: ContactSource) {
    self.name = name
    self.email = email
    self.photo = photo
    self.source = source
  }
}

/// recipient suggestions: the address book autocomplete searches, and how typed text ranks it
/// (`shared/src/contact-match.ts`).
public enum ContactMatch {
  /// the address book autocomplete searches, one entry per address: the first entry for an
  /// address wins (callers list saved contacts first), and later ones only fill in its missing
  /// name or photo.
  public static func mergeBook(_ entries: some Sequence<BookEntry>) -> [BookEntry] {
    var merged: [BookEntry] = []
    var positions: [String: Int] = [:]
    for entry in entries {
      let key = PlainAddress.addressKey(entry.email)
      if let position = positions[key] {
        let known = merged[position]
        if (known.name.isEmpty && !entry.name.isEmpty) || (known.photo == nil && entry.photo != nil)
        {
          merged[position] = BookEntry(
            name: known.name.isEmpty ? entry.name : known.name, email: known.email,
            photo: known.photo ?? entry.photo, source: known.source)
        }
      } else {
        positions[key] = merged.count
        merged.append(entry)
      }
    }
    return merged
  }

  /// fold text as matching compares it: lower-cased, accents dropped (`José` → `jose`).
  public static func foldText(_ text: String) -> String {
    let decomposed = text.lowercased().decomposedStringWithCanonicalMapping
    return String(
      String.UnicodeScalarView(
        decomposed.unicodeScalars.filter { scalar in !JavaScriptText.isMark(scalar.value) }))
  }

  private static let wordBreaks = Set(".,-_@+'\"()".unicodeScalars)

  /// the words of a name or address, folded, split at spaces and punctuation.
  public static func contactWords(_ text: String) -> [String] {
    foldText(text).unicodeScalars
      .split(whereSeparator: { scalar in
        JavaScriptText.isWhitespace(scalar) || wordBreaks.contains(scalar)
      })
      .map { word in String(String.UnicodeScalarView(word)) }
  }

  /// how well an entry matches what's typed; 0 for no match.
  ///
  /// Every typed word must start a word of the name or address, in any order. Whole-address and
  /// name starts score highest; saved contacts beat others, and named ones beat bare addresses.
  public static func matchScore(_ entry: BookEntry, query: String) -> Int {
    let typed = foldText(JavaScriptText.trim(query))
    let typedWords = contactWords(typed)
    guard let firstWord = typedWords.first else { return 0 }
    let nameWords = contactWords(entry.name)
    let allWords = nameWords + contactWords(entry.email)
    let everyWordMatches = typedWords.allSatisfy { word in
      allWords.contains { part in JavaScriptText.startsWith(part, word) }
    }
    guard everyWordMatches else { return 0 }
    var score = 1
    if JavaScriptText.startsWith(foldText(entry.email), typed) { score += 4 }
    if JavaScriptText.startsWith(foldText(entry.name), typed) { score += 4 }
    if nameWords.contains(where: { part in JavaScriptText.startsWith(part, firstWord) }) {
      score += 2
    }
    if entry.source == .connections { score += 3 }
    if !entry.name.isEmpty { score += 1 }
    return score
  }

  /// the best `limit` entries for what's typed, best first, leaving out the addresses in `exclude`
  /// (already chosen).
  ///
  /// Ties go by name (or address, when unnamed), then address.
  public static func searchContacts(
    _ book: [BookEntry], query: String, exclude: [String] = [], limit: Int = 6
  ) -> [BookEntry] {
    let excluded = Set(exclude.map(PlainAddress.addressKey))
    let scored = book.enumerated()
      .filter { _, entry in !excluded.contains(PlainAddress.addressKey(entry.email)) }
      .map { index, entry in
        (index: index, entry: entry, score: matchScore(entry, query: query))
      }
      .filter { candidate in candidate.score > 0 }
    let sorted = scored.sorted { left, right in
      if left.score != right.score { return left.score > right.score }
      let byName = JavaScriptText.compare(
        foldText(left.entry.name.isEmpty ? left.entry.email : left.entry.name),
        foldText(right.entry.name.isEmpty ? right.entry.email : right.entry.name))
      if byName != 0 { return byName < 0 }
      let byAddress = JavaScriptText.compare(
        PlainAddress.addressKey(left.entry.email), PlainAddress.addressKey(right.entry.email))
      if byAddress != 0 {
        return byAddress < 0
      } else {
        return left.index < right.index
      }
    }
    return sorted.prefix(max(limit, 0)).map { candidate in candidate.entry }
  }

  /// the address book of `contacts`: saved contacts first, then other contacts, merged by
  /// ``mergeBook(_:)``.
  public static func contactBook(_ contacts: [Contact]) -> [BookEntry] {
    let ordered = contacts.filter { !$0.other } + contacts.filter(\.other)
    return mergeBook(
      ordered.flatMap { contact in
        contact.emails.map { email in
          BookEntry(
            name: contact.name, email: email, photo: contact.photoUrl,
            source: contact.other ? .other : .connections)
        }
      })
  }

  /// contacts matching what's typed in a recipient field, best first: ``searchContacts(_:query:exclude:limit:)``
  /// over ``contactBook(_:)``.
  public static func suggestContacts(
    _ contacts: [Contact], query: String, exclude: [String] = [], limit: Int = 6
  ) -> [Mailbox] {
    searchContacts(contactBook(contacts), query: query, exclude: exclude, limit: limit).map {
      Mailbox(name: $0.name, email: $0.email)
    }
  }
}
