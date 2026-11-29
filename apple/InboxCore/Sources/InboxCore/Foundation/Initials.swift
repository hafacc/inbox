import Foundation

/// who an avatar stands for: a display name (may be empty) and an address.
public struct InitialsPerson: Sendable, Hashable, Codable {
  /// display name, empty when none.
  public let name: String
  /// address.
  public let email: String

  /// make a person from a name and an address.
  public init(name: String, email: String) {
    self.name = name
    self.email = email
  }
}

/// the letters an avatar shows (`shared/src/initials.ts`).
public enum Initials {
  /// an avatar's letters: the first letters of a name's first and last words (only the first
  /// word's when `single`), else the address's first character, upper-cased; "?" when there is
  /// neither.
  ///
  /// Words are runs of letters, digits and combining marks, so `Mary-Kate O'Neil` gives `MN`, and
  /// a letter keeps the accents that follow it.
  public static func initials(_ person: InitialsPerson, single: Bool = false) -> String {
    var letters: [String] = []
    var word: [Unicode.Scalar] = []
    func finishWord() {
      if let first = word.firstIndex(where: { scalar in
        JavaScriptText.isLetterOrNumber(scalar.value)
      }) {
        var letter = String.UnicodeScalarView([word[first]])
        for scalar in word[(first + 1)...] {
          guard JavaScriptText.isMark(scalar.value) else { break }
          letter.append(scalar)
        }
        letters.append(String(letter))
      }
      word = []
    }
    for scalar in person.name.unicodeScalars {
      let value = scalar.value
      if JavaScriptText.isLetterOrNumber(value) || JavaScriptText.isMark(value) {
        word.append(scalar)
      } else {
        finishWord()
      }
    }
    finishWord()
    if letters.isEmpty {
      let first = JavaScriptText.trim(person.email).unicodeScalars.first
      return first.map { scalar in String(scalar).uppercased() } ?? "?"
    } else if letters.count == 1 || single {
      return letters[0].uppercased()
    } else {
      return (letters[0] + (letters.last ?? "")).uppercased()
    }
  }
}
