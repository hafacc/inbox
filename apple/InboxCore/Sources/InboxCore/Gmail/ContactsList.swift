import Foundation

/// a Google contact reduced to its name, addresses and photo (Android core's `Contact`).
public struct Contact: Sendable, Hashable, Codable {
  /// people API resource name, such as `people/c123` or `otherContacts/c456`.
  public var resourceName: String
  /// display name; may be empty.
  public var name: String
  /// email addresses, primary first.
  public var emails: [String]
  /// whether it is an "other contact" (someone mailed) rather than a saved contact.
  public var other: Bool
  /// photo URL without a size, or nil when there is none or only Google's placeholder.
  public var photoUrl: String?

  /// a contact with these parts.
  public init(resourceName: String, name: String, emails: [String], other: Bool, photoUrl: String?)
  {
    self.resourceName = resourceName
    self.name = name
    self.emails = emails
    self.other = other
    self.photoUrl = photoUrl
  }
}

extension ContactSource {
  /// path under `https://people.googleapis.com/v1/`.
  var path: String { self == .connections ? "people/me/connections" : "otherContacts" }
  /// name of the parameter listing the fields to return.
  var fieldsParam: String { self == .connections ? "personFields" : "readMask" }
}

/// one page of a contacts list: the contacts on it and the next page's token.
public struct ContactsPage: Sendable, Hashable {
  /// the contacts on the page; people with no address are left out.
  public var contacts: [Contact]
  /// token for the next page, if any.
  public var nextPageToken: String?
}

private struct ListedFieldMetadata: Decodable {
  var primary: Bool?
}

private struct ListedName: Decodable {
  var displayName: String?
  var metadata: ListedFieldMetadata?
}

private struct ListedEmail: Decodable {
  var value: String?
  var metadata: ListedFieldMetadata?
}

private struct ListedPhoto: Decodable {
  var url: String?
  var `default`: Bool?
  var metadata: ListedFieldMetadata?
}

private struct ListedPersonMetadata: Decodable {
  var deleted: Bool?
}

private struct ListedPerson: Decodable {
  var resourceName: String?
  var metadata: ListedPersonMetadata?
  var names: [ListedName]?
  var emailAddresses: [ListedEmail]?
  var photos: [ListedPhoto]?
}

private struct ListedPeople: Decodable {
  var connections: [ListedPerson]?
  var otherContacts: [ListedPerson]?
  var nextPageToken: String?
}

extension PeopleClient {
  /// `personFields` / `readMask` every list asks for.
  public static let contactFields = "names,emailAddresses,photos,metadata"

  /// one page of `source`, after `pageToken` (Android core's `PeopleClient.page`): each person's
  /// primary name, addresses primary first and once each, and primary photo unless it is Google's
  /// placeholder.
  public func page(_ source: ContactSource, pageToken: String?) async throws -> ContactsPage {
    var parameters = [(source.fieldsParam, Self.contactFields), ("pageSize", "1000")]
    if let pageToken { parameters.append(("pageToken", pageToken)) }
    let data = try await googleRequest(
      tokens: tokens, transport: transport, method: "GET",
      url: Self.base + source.path + "?" + queryString(parameters))
    let page = try googleDecoder.decode(ListedPeople.self, from: data)
    let people = (source == .connections ? page.connections : page.otherContacts) ?? []
    let contacts = people.compactMap { person -> Contact? in
      guard person.metadata?.deleted != true, let resourceName = person.resourceName,
        !resourceName.isEmpty
      else { return nil }
      var seen: Set<String> = []
      let emails = primaryFirst(person.emailAddresses ?? [], \.metadata?.primary)
        .compactMap { email -> String? in
          let value = JavaScriptText.trim(email.value ?? "")
          return value.isEmpty ? nil : value
        }
        .filter { seen.insert(PlainAddress.addressKey($0)).inserted }
      if !emails.isEmpty {
        let name = primaryFirst(person.names ?? [], \.metadata?.primary).first?.displayName ?? ""
        return Contact(
          resourceName: resourceName, name: JavaScriptText.trim(name), emails: emails,
          other: source == .other, photoUrl: photo(person.photos))
      } else {
        return nil
      }
    }
    return ContactsPage(contacts: contacts, nextPageToken: page.nextPageToken)
  }
}

// the primary items first, the rest in order.
private func primaryFirst<Item>(_ items: [Item], _ primary: (Item) -> Bool?) -> [Item] {
  items.filter { primary($0) == true } + items.filter { primary($0) != true }
}

// the primary photo, else the first; none when it is Google's generated placeholder.
private func photo(_ photos: [ListedPhoto]?) -> String? {
  guard let photo = photos?.first(where: { $0.metadata?.primary == true }) ?? photos?.first,
    photo.default != true, let url = photo.url, !JavaScriptText.trim(url).isEmpty
  else { return nil }
  return url
}

/// contact photos by address (Android's `ContactsStore.photos` and core's `sizedPhotoUrl`).
public enum ContactPhotos {
  /// photo URLs (without a size) by address key; saved contacts win over other contacts.
  public static func photoMap(_ contacts: [Contact]) -> [String: String] {
    var photos: [String: String] = [:]
    for contact in contacts.filter(\.other) + contacts.filter({ !$0.other }) {
      guard let url = contact.photoUrl else { continue }
      for email in contact.emails { photos[PlainAddress.addressKey(email)] = url }
    }
    return photos
  }

  /// a contact photo URL asking for `pixels` device pixels: its `sz` query parameter set,
  /// replacing any there.
  public static func sizedPhotoUrl(_ url: String, pixels: Int) -> String {
    let base: Substring
    let fragment: Substring
    if let hash = url.firstIndex(of: "#") {
      base = url[..<hash]
      fragment = url[hash...]
    } else {
      base = url[...]
      fragment = ""
    }
    let sized: String
    if let match = base.firstMatch(of: /([?&])sz=[^&#]*/) {
      sized = base.replacingCharacters(in: match.range, with: "\(match.output.1)sz=\(pixels)")
    } else {
      sized = "\(base)\(base.contains("?") ? "&" : "?")sz=\(pixels)"
    }
    return sized + fragment
  }
}
