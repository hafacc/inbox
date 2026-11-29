import Foundation
import Testing

@testable import InboxCore

/// a fixture's local `YYYY-MM-DDTHH:mm:ss` in New York, epoch ms.
func snoozeLocal(_ iso: String?) throws -> Int64 {
  try #require(
    iso.flatMap { text in LocalTime.toEpoch(text, timeZone: newYork) }, "\(iso ?? "nil")")
}

/// a fixture's counters (`{id: {c, t}}`).
func snoozeCounters(_ raw: JSONValue?) -> [String: SnoozeSetEntry] {
  var out: [String: SnoozeSetEntry] = [:]
  for (id, entry) in raw?.objectValue ?? [:] {
    if let count = entry["c"]?.doubleValue, let time = entry["t"]?.int64Value {
      out[id] = SnoozeSetEntry(count: count, bumpedAt: time)
    }
  }
  return out
}

/// a fixture's partition: its fields as saved, missing ones empty.
func snoozePartition(_ deviceId: String, _ raw: JSONValue?) -> SnoozeDevicePartition {
  var lastCustom: SnoozeLastCustom?
  if let target = raw?["lastCustom"]?["target"]?.int64Value,
    let at = raw?["lastCustom"]?["at"]?.int64Value
  {
    lastCustom = SnoozeLastCustom(target: target, at: at)
  }
  var picks: [String: Int] = [:]
  for (key, count) in raw?["picks"]?.objectValue ?? [:] {
    if let value = count.intValue { picks[key] = value }
  }
  return SnoozeDevicePartition(
    deviceId: deviceId, sets: snoozeCounters(raw?["sets"]), tod: snoozeCounters(raw?["tod"]),
    lastCustom: lastCustom, picks: picks)
}

/// a fixture case's partitions, named `p0`, `p1`, ….
func snoozePartitions(_ testCase: JSONValue) -> [SnoozeDevicePartition] {
  (testCase["partitions"]?.arrayValue ?? []).enumerated().map { index, raw in
    snoozePartition("p\(index)", raw)
  }
}

/// a fixture's list of strings.
func snoozeStrings(_ raw: JSONValue?) -> [String] {
  (raw?.arrayValue ?? []).compactMap(\.stringValue)
}
