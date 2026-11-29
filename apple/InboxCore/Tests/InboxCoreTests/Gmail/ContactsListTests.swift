import Foundation
import Testing

@testable import InboxCore

private func answer(_ text: String) -> HTTPResponse {
  HTTPResponse(status: 200, body: Data(text.utf8))
}

@Test func asksForPhotosAndKeepsThePrimaryRealOne() async throws {
  let transport = ScriptedTransport([
    answer(
      #"""
      {"connections":[
        {"resourceName":"people/c1","emailAddresses":[{"value":"a@example.com"}],
         "photos":[{"url":"https://lh3.googleusercontent.com/first","metadata":{"source":{"type":"PROFILE"}}},
                   {"url":"https://lh3.googleusercontent.com/primary","metadata":{"primary":true}}]},
        {"resourceName":"people/c2","emailAddresses":[{"value":"b@example.com"}],
         "photos":[{"url":"https://lh3.googleusercontent.com/letter","default":true,"metadata":{"primary":true}}]},
        {"resourceName":"people/c3","emailAddresses":[{"value":"c@example.com"}]}
      ]}
      """#)
  ])
  let client = PeopleClient(tokens: CountingTokens(), transport: transport)
  let page = try await client.page(.connections, pageToken: nil)
  #expect(page.contacts.map(\.photoUrl) == ["https://lh3.googleusercontent.com/primary", nil, nil])
  #expect(
    transport.requests.single?.url?.absoluteString.contains(
      "personFields=names%2CemailAddresses%2Cphotos%2Cmetadata") == true)
}

@Test func takesThePrimaryNameAndPutsThePrimaryAddressFirstOnceEach() async throws {
  let transport = ScriptedTransport([
    answer(
      #"""
      {"connections":[
        {"resourceName":"people/c1",
         "names":[{"displayName":"Maya"},{"displayName":"Maya Chen","metadata":{"primary":true}}],
         "emailAddresses":[{"value":"maya@work.example.net"},{"value":"maya.chen@gmail.example.com","metadata":{"primary":true}},
                           {"value":"MAYA@work.example.net"}]}
      ]}
      """#)
  ])
  let client = PeopleClient(tokens: CountingTokens(), transport: transport)
  let contact = try await client.page(.connections, pageToken: nil).contacts.single
  #expect(contact?.name == "Maya Chen")
  #expect(contact?.emails == ["maya.chen@gmail.example.com", "maya@work.example.net"])
}

@Test func sizesAPhotoUrlReplacingASizeAlreadyThere() {
  #expect(
    ContactPhotos.sizedPhotoUrl("https://lh3.googleusercontent.com/a/x", pixels: 96)
      == "https://lh3.googleusercontent.com/a/x?sz=96")
  #expect(
    ContactPhotos.sizedPhotoUrl("https://lh3.googleusercontent.com/a/x?k=1", pixels: 64)
      == "https://lh3.googleusercontent.com/a/x?k=1&sz=64")
  #expect(
    ContactPhotos.sizedPhotoUrl("https://lh3.googleusercontent.com/a/x?sz=100&k=1", pixels: 48)
      == "https://lh3.googleusercontent.com/a/x?sz=48&k=1")
}

@Test func savedContactsPhotosWin() {
  let contacts = [
    Contact(
      resourceName: "people/c1", name: "", emails: ["Maya@example.com"], other: false,
      photoUrl: "saved"),
    Contact(
      resourceName: "otherContacts/c2", name: "", emails: ["maya@example.com", "sam@example.com"],
      other: true, photoUrl: "other"),
  ]
  #expect(
    ContactPhotos.photoMap(contacts) == ["maya@example.com": "saved", "sam@example.com": "other"])
}

extension Array {
  fileprivate var single: Element? { count == 1 ? first : nil }
}
