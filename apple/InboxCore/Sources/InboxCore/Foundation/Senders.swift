import Foundation

/// how a row and a message header name people (Android core's `ThreadSummary.kt`).
public enum Senders {
  /// a person's name as shown: "me" for the account itself, else their name, else the address's
  /// local part.
  public static func displayName(_ person: InitialsPerson, selfEmail: String) -> String {
    let name = JavaScriptText.trim(person.name)
    if person.email.lowercased() == selfEmail.lowercased() {
      return "me"
    } else if !name.isEmpty {
      return name
    } else {
      return localPart(person.email)
    }
  }

  /// a row's sender column: one sender by full name, several by first names (up to three, then
  /// " …"), "(no sender)" for none.
  public static func sendersLabel(_ senders: [InitialsPerson], selfEmail: String) -> String {
    if senders.isEmpty {
      return "(no sender)"
    } else if senders.count == 1 {
      return displayName(senders[0], selfEmail: selfEmail)
    } else {
      let names = senders.map { person in
        person.email.lowercased() == selfEmail.lowercased() ? "me" : firstName(person)
      }
      let shown = names.prefix(3).joined(separator: ", ")
      return names.count > 3 ? "\(shown) …" : shown
    }
  }

  private static func firstName(_ person: InitialsPerson) -> String {
    let name = JavaScriptText.trim(person.name)
    if name.isEmpty {
      return localPart(person.email)
    } else {
      return String(name.split(whereSeparator: \.isWhitespace).first ?? "")
    }
  }

  private static func localPart(_ email: String) -> String {
    String(email.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
  }
}
