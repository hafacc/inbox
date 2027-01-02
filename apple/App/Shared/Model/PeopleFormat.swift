import Foundation
import InboxCore

/// how people read on rows and headers, as Android's `ThreadSummary` shows them; initials and
/// address parsing are InboxCore's.
enum PeopleFormat {
  /// an avatar's letters (InboxCore's `Initials`).
  static func initials(_ person: Person, single: Bool = false) -> String {
    Initials.initials(person.initialsPerson, single: single)
  }

  /// a person's name as shown (InboxCore's `Senders`): "me" for the account's own address.
  static func displayName(_ person: Person, selfEmail: String) -> String {
    Senders.displayName(person.initialsPerson, selfEmail: selfEmail)
  }

  /// a row's senders (InboxCore's `Senders`): one shown whole, more by first name, three at most.
  static func sendersLabel(_ senders: [Person], selfEmail: String) -> String {
    Senders.sendersLabel(senders.map(\.initialsPerson), selfEmail: selfEmail)
  }

  /// a header's recipients line: names joined by commas, or "undisclosed recipients" for none.
  static func recipientsLine(_ people: [Person], selfEmail: String) -> String {
    let line = people.map { displayName($0, selfEmail: selfEmail) }.joined(separator: ", ")
    return line.isEmpty ? "undisclosed recipients" : line
  }

  /// one `Name <address>` or bare address; nil when it holds no address.
  static func parseAddress(_ text: String) -> Person? {
    let mailbox = Mime.parseAddress(text)
    return mailbox.email.contains("@") ? Person(name: mailbox.name, email: mailbox.email) : nil
  }

  /// a header's address list.
  static func parseAddressList(_ text: String?) -> [Person] {
    Mime.parseAddressList(text).filter { $0.email.contains("@") }.map {
      Person(name: $0.name, email: $0.email)
    }
  }
}

extension Person {
  /// this person as InboxCore's name rules take them.
  var initialsPerson: InitialsPerson { InitialsPerson(name: name, email: email) }
}
