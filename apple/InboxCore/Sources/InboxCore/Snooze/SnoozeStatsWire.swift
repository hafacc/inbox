import Foundation

/// amounts to add to the shared counts, in their scaled units.
public struct SnoozeVoteDeltas: Sendable, Hashable {
  /// per set id.
  public let sets: [String: Double]
  /// per `HHMM` quick-time slot.
  public let tod: [String: Double]

  /// make deltas from their parts.
  public init(sets: [String: Double], tod: [String: Double]) {
    self.sets = sets
    self.tod = tod
  }
}

/// the shared learned counts as Firestore stores them (`shared/src/snooze-stats-wire.ts`): each
/// vote is saved scaled up by how late it was cast, so adding one is a plain addition.
public enum SnoozeStatsWire {
  private static let dayMs = 86_400_000.0

  /// the instant shared counts are scaled from: 2026-01-01 UTC, epoch milliseconds.
  public static let voteEpoch: Int64 = 1_767_225_600_000

  /// the field of the shared counts doc holding set counts.
  public static let sharedSetsField = "setCounts"

  /// parse a learned counts doc (`users/{uid}/meta/snoozeStats`, or schedule send's own): each
  /// scaled count reads as that count at `voteEpoch`; counts at or below 0 are dropped.
  public static func sharedFromWire(_ raw: JSONValue?) -> SnoozeDevicePartition {
    let record = raw?.objectValue ?? [:]
    return SnoozeDevicePartition(
      deviceId: "shared",
      sets: sharedCounters(record[sharedSetsField]) { id in
        SnoozeSuggest.splitSetId(id).allSatisfy(SnoozeSuggest.isKey)
      },
      tod: sharedCounters(record["tod"], SnoozeSuggest.isSlot),
      lastCustom: normalizeLastCustom(record["lastCustom"]),
      picks: normalizePicks(record["picks"]))
  }

  /// what to add to the shared counts to take them from `before` to `after`.
  public static func voteDeltas(_ before: SnoozeDevicePartition, _ after: SnoozeDevicePartition)
    -> SnoozeVoteDeltas
  {
    SnoozeVoteDeltas(
      sets: counterDeltas(before.sets, after.sets, SnoozeSuggest.setHalfLifeDays),
      tod: counterDeltas(before.tod, after.tod) { _ in SnoozeSuggest.todHalfLifeDays })
  }

  /// the same deltas with their signs flipped, to take a vote back.
  public static func negated(_ deltas: SnoozeVoteDeltas) -> SnoozeVoteDeltas {
    SnoozeVoteDeltas(
      sets: deltas.sets.mapValues { delta in -delta },
      tod: deltas.tod.mapValues { delta in -delta })
  }

  /// `snoozePickLog/global` as 21 counts: index 0 is `none`, 1 to 20 the ranks; missing or
  /// non-integer fields read 0.
  public static func globalPickCounts(_ raw: JSONValue?) -> [Int64] {
    let data = raw?.objectValue ?? [:]
    return (0...20).map { position in
      data[position == 0 ? "none" : "\(position)"]?.int64Value ?? 0
    }
  }

  private static func normalizeLastCustom(_ raw: JSONValue?) -> SnoozeLastCustom? {
    if let target = raw?["target"]?.int64Value, let at = raw?["at"]?.int64Value {
      return SnoozeLastCustom(target: target, at: at)
    } else {
      return nil
    }
  }

  private static func normalizePicks(_ raw: JSONValue?) -> [String: Int] {
    var out: [String: Int] = [:]
    for (key, count) in raw?.objectValue ?? [:] {
      guard SnoozeSuggest.isPickKey(key), let value = count.doubleValue,
        value.rounded() == value, abs(value) <= 9_007_199_254_740_991, value > 0
      else { continue }
      out[key] = Int(value)
    }
    return out
  }

  private static func scaled(_ entry: SnoozeSetEntry?, _ halfLifeDays: Int) -> Double {
    if let entry {
      return entry.count
        * pow(2, Double(entry.bumpedAt - voteEpoch) / (Double(halfLifeDays) * dayMs))
    } else {
      return 0
    }
  }

  private static func sharedCounters(_ raw: JSONValue?, _ validId: (String) -> Bool)
    -> [String: SnoozeSetEntry]
  {
    var out: [String: SnoozeSetEntry] = [:]
    for (id, count) in raw?.objectValue ?? [:] {
      if validId(id), let value = count.doubleValue, value.isFinite, value > 0 {
        out[id] = SnoozeSetEntry(count: value, bumpedAt: voteEpoch)
      }
    }
    return out
  }

  private static func counterDeltas(
    _ before: [String: SnoozeSetEntry], _ after: [String: SnoozeSetEntry],
    _ halfLifeOf: (String) -> Int
  ) -> [String: Double] {
    var out: [String: Double] = [:]
    for id in Set(before.keys).union(after.keys) where before[id] != after[id] {
      let halfLife = halfLifeOf(id)
      let delta = scaled(after[id], halfLife) - scaled(before[id], halfLife)
      if delta != 0 { out[id] = delta }
    }
    return out
  }
}
