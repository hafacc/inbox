import Foundation

@testable import InboxCore

/// a fixture value decoded as a `Decodable` type, by way of its JSON.
func readingDecode<Value: Decodable>(_ value: JSONValue?, as type: Value.Type) throws -> Value {
  try JSONDecoder().decode(type, from: JSONEncoder().encode(value ?? .null))
}
