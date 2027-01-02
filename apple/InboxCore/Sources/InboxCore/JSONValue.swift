import Foundation

/// any JSON value, kept whole so fields this version doesn't know survive a read and a write.
public enum JSONValue: Sendable, Hashable, Codable {
  /// `null`.
  case null
  /// `true` or `false`.
  case bool(Bool)
  /// a number; JSON doesn't tell whole numbers apart, so neither does this.
  case number(Double)
  /// text.
  case string(String)
  /// a list of values.
  case array([JSONValue])
  /// values by name.
  case object([String: JSONValue])

  /// decode whatever JSON value is there.
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([JSONValue].self) {
      self = .array(value)
    } else {
      self = .object(try container.decode([String: JSONValue].self))
    }
  }

  /// encode the value as the JSON it stands for.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null: try container.encodeNil()
    case .bool(let value): try container.encode(value)
    case .number(let value):
      if let whole = Int64(exactly: value) {
        try container.encode(whole)
      } else {
        try container.encode(value)
      }
    case .string(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    }
  }

  /// parse raw JSON; nil when it isn't JSON at all.
  public static func parse(_ data: Data) -> JSONValue? {
    try? JSONDecoder().decode(JSONValue.self, from: data)
  }

  /// the object, when the value is one.
  public var objectValue: [String: JSONValue]? {
    if case .object(let value) = self { value } else { nil }
  }

  /// the list, when the value is one.
  public var arrayValue: [JSONValue]? {
    if case .array(let value) = self { value } else { nil }
  }

  /// the text, when the value is text.
  public var stringValue: String? {
    if case .string(let value) = self { value } else { nil }
  }

  /// the truth value, when the value is one.
  public var boolValue: Bool? {
    if case .bool(let value) = self { value } else { nil }
  }

  /// the number, when the value is one.
  public var doubleValue: Double? {
    if case .number(let value) = self { value } else { nil }
  }

  /// the number as a whole number, when it is one.
  public var intValue: Int? {
    if case .number(let value) = self { Int(exactly: value) } else { nil }
  }

  /// the number as a whole 64-bit number (epoch milliseconds), when it is one.
  public var int64Value: Int64? {
    if case .number(let value) = self { Int64(exactly: value) } else { nil }
  }

  /// whether the value is `null`.
  public var isNull: Bool { self == .null }

  /// the value under a key of an object; nil for a missing key or a value that isn't an object.
  public subscript(key: String) -> JSONValue? {
    objectValue?[key]
  }

  /// decode the value as a `Decodable` type.
  public func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
    try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
  }
}
