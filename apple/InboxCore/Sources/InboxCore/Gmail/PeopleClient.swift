import Foundation

/// a contact as the People API returns it, reduced to its name, addresses and photo.
public struct PeoplePerson: Codable, Sendable, Hashable {
  /// one of a person's names.
  public struct Name: Codable, Sendable, Hashable {
    /// the name as shown.
    public var displayName: String?
  }

  /// one of a person's addresses.
  public struct Email: Codable, Sendable, Hashable {
    /// the address.
    public var value: String?
  }

  /// one of a person's photos.
  public struct Photo: Codable, Sendable, Hashable {
    /// where the photo is.
    public var url: String?
    /// whether Google drew it from the initials.
    public var `default`: Bool?
  }

  /// the person's resource name, `people/…` or `otherContacts/…`.
  public var resourceName: String?
  /// names, primary first.
  public var names: [Name]?
  /// addresses, primary first.
  public var emailAddresses: [Email]?
  /// photos, primary first.
  public var photos: [Photo]?

  /// the name shown for the person, or empty.
  public var displayName: String { names?.first?.displayName ?? "" }
  /// the person's addresses.
  public var emails: [String] { emailAddresses?.compactMap(\.value) ?? [] }
}

/// one search match of the People API.
struct PeopleSearchResult: Decodable {
  var person: PeoplePerson?
}

/// a People API search answer.
struct PeopleSearchResponse: Decodable {
  var results: [PeopleSearchResult]?
}

/// the People API calls the composer's address suggestions make: the user's contacts and the
/// people they mailed ("other contacts"), searched by name or address.
public struct PeopleClient: Sendable {
  static let base = "https://people.googleapis.com/v1/"

  let tokens: any TokenSource
  let transport: any HTTPTransport

  /// a client calling the People API with tokens from `tokens` over `transport`.
  public init(tokens: any TokenSource, transport: any HTTPTransport = URLSessionTransport()) {
    self.tokens = tokens
    self.transport = transport
  }

  private func search(path: String, query: String, mask: String) async throws -> [PeoplePerson] {
    let parameters = [("query", query), ("readMask", mask), ("pageSize", "10")]
    let data = try await googleRequest(
      tokens: tokens, transport: transport, method: "GET",
      url: Self.base + path + "?" + queryString(parameters))
    return try googleDecoder.decode(PeopleSearchResponse.self, from: data).results?
      .compactMap(\.person) ?? []
  }

  /// saved contacts matching `query`, best first.
  public func searchContacts(_ query: String) async throws -> [PeoplePerson] {
    try await search(
      path: "people:searchContacts", query: query, mask: "names,emailAddresses,photos")
  }

  /// people the user mailed matching `query`, best first.
  public func searchOtherContacts(_ query: String) async throws -> [PeoplePerson] {
    try await search(path: "otherContacts:search", query: query, mask: "names,emailAddresses")
  }
}
