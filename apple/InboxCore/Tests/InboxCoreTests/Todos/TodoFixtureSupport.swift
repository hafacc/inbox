import Foundation
import Testing

@testable import InboxCore

/// `value` as a JSON value, as it encodes.
func todoJSON(_ value: some Encodable) throws -> JSONValue {
  try #require(JSONValue.parse(JSONEncoder().encode(value)))
}

/// `base` (a whole object) with the fields of `partial` laid over it.
func merged(_ base: JSONValue, _ partial: JSONValue?) -> JSONValue {
  var object = base.objectValue ?? [:]
  for (key, value) in partial?.objectValue ?? [:] {
    object[key] = value
  }
  return .object(object)
}

/// a fixture todo: `base` with the fields of `partial` replaced.
func fixtureTodo(_ base: JSONValue, _ partial: JSONValue?) throws -> Todo {
  try merged(base, partial).decode(Todo.self)
}

/// a fixture todo made as `newTodo(id, id, 0)` with the fields of `partial` replaced.
func newFixtureTodo(_ partial: JSONValue) throws -> Todo {
  let id = partial["id"]?.stringValue ?? "a"
  return try fixtureTodo(todoJSON(TodoRules.newTodo(id: id, text: id, now: 0)), partial)
}

/// the labels a tag fixture lists.
func fixtureLabels(_ value: JSONValue?) throws -> [TagLabel] {
  try #require(value).decode([TagLabel].self)
}
