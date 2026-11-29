import Foundation
import Testing

@testable import InboxCore

/// the repo's `shared/` folders the tests read, copied into the test bundle through the links
/// beside these files, as Xcode Cloud runs the tests on a machine without the repo.
let sharedFolder = Bundle.module.resourceURL!

/// the repo's `shared/testdata`, the fixtures web and Android run too.
let sharedTestdata = sharedFolder.appendingPathComponent("testdata")

/// the zone the shared fixtures are written for (`shared/test-setup.ts`).
let newYork = TimeZone(identifier: "America/New_York")!

/// the raw bytes of `shared/testdata/<name>`.
func fixtureData(_ name: String) throws -> Data {
  try Data(contentsOf: sharedTestdata.appendingPathComponent(name))
}

/// `shared/testdata/<name>` as a JSON value.
func fixture(_ name: String) throws -> JSONValue {
  try #require(JSONValue.parse(fixtureData(name)), "\(name) is not JSON")
}

/// `shared/testdata/<name>` decoded as a `Decodable` type.
func fixture<Value: Decodable>(_ name: String, as type: Value.Type) throws -> Value {
  try JSONDecoder().decode(type, from: fixtureData(name))
}

/// a fixture file's cases under `key`; fails the test when there are none, so a renamed key
/// can't pass by running nothing.
func fixtureCases(_ fixtures: JSONValue, _ key: String) throws -> [JSONValue] {
  let cases = try #require(fixtures[key]?.arrayValue, "no \(key) in the fixtures")
  try #require(!cases.isEmpty, "\(key) has no cases")
  return cases
}

/// a fixture case's `name`, for a failure message.
func caseName(_ testCase: JSONValue) -> Comment {
  Comment(rawValue: testCase["name"]?.stringValue ?? "?")
}

/// a fixture's tagged todos (`text`, `modifiedAt`), for `Tags.tagUses`.
func taggedTexts(_ todos: JSONValue?) throws -> [TaggedText] {
  try #require(todos?.arrayValue).map { todo in
    TaggedText(
      text: try #require(todo["text"]?.stringValue),
      modifiedAt: try #require(todo["modifiedAt"]?.int64Value))
  }
}

/// a fixture's `PlainPiece`s (`{kind: text|tag, text}`).
func plainPieces(_ pieces: JSONValue?) throws -> [PlainPiece] {
  try #require(pieces?.arrayValue).map { piece in
    PlainPiece(
      text: try #require(piece["text"]?.stringValue), tag: piece["kind"]?.stringValue == "tag")
  }
}

/// a fixture's tag record (tag key to epoch milliseconds), empty when absent.
func tagRecord(_ record: JSONValue?) throws -> [String: Int64] {
  try (record?.objectValue ?? [:]).mapValues { time in try #require(time.int64Value) }
}
