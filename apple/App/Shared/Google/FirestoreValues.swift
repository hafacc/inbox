import FirebaseFirestore
import Foundation
import InboxCore

/// converting between Firestore's values and InboxCore's JSON values.
enum FirestoreValues {
  /// a Firestore value as JSON: timestamps as epoch milliseconds, unknown kinds as null.
  static func json(_ value: Any) -> JSONValue {
    switch value {
    case let timestamp as Timestamp:
      return .number((timestamp.dateValue().timeIntervalSince1970 * 1000).rounded())
    case let number as NSNumber:
      return CFGetTypeID(number) == CFBooleanGetTypeID()
        ? .bool(number.boolValue) : .number(number.doubleValue)
    case let text as String:
      return .string(text)
    case let list as [Any]:
      return .array(list.map(json))
    case let map as [String: Any]:
      return .object(map.mapValues(json))
    default:
      return .null
    }
  }

  /// a document's fields as JSON.
  static func fields(_ data: [String: Any]?) -> [String: JSONValue] {
    (data ?? [:]).mapValues(json)
  }

  /// a JSON value as Firestore writes it: whole numbers as integers, which the rules check for.
  static func firestore(_ value: JSONValue) -> Any {
    switch value {
    case .null: NSNull()
    case .bool(let flag): flag
    case .number(let number): Int64(exactly: number).map { $0 as Any } ?? number
    case .string(let text): text
    case .array(let list): list.map(firestore)
    case .object(let map): map.mapValues(firestore)
    }
  }

  /// JSON fields as a Firestore document.
  static func document(_ fields: [String: JSONValue]) -> [String: Any] {
    fields.mapValues(firestore)
  }
}
