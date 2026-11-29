import Foundation

/// where a snooze's time came from.
public enum SnoozeSource: String, Sendable, Hashable, Codable {
  /// a ranked suggestion row.
  case suggestion
  /// the "Last" row, the newest custom time.
  case last
  /// a time picked by hand.
  case custom
}

/// a decayed count as of `bumpedAt`: one learned set of keys, or one quick-time clock slot.
public struct SnoozeSetEntry: Sendable, Hashable, Codable {
  /// the count.
  public var count: Double
  /// when the count was last bumped, epoch milliseconds.
  public var bumpedAt: Int64

  private enum CodingKeys: String, CodingKey {
    case count = "c"
    case bumpedAt = "t"
  }

  /// make an entry from its count and time.
  public init(count: Double, bumpedAt: Int64) {
    self.count = count
    self.bumpedAt = bumpedAt
  }
}

/// the newest custom snooze: where it went and when it was made, epoch milliseconds.
public struct SnoozeLastCustom: Sendable, Hashable, Codable {
  /// the snooze's end.
  public let target: Int64
  /// when it was made.
  public let at: Int64

  /// make a last custom pick from its target and time.
  public init(target: Int64, at: Int64) {
    self.target = target
    self.at = at
  }
}

/// one device's snooze-learning state (TS `DevicePartition`).
public struct SnoozeDevicePartition: Sendable, Hashable, Codable {
  /// the device the counts belong to.
  public var deviceId: String
  /// counts per set id (see `SnoozeSuggest.canonicalSetId`).
  public var sets: [String: SnoozeSetEntry]
  /// date-independent counts per `HHMM` clock slot, for the custom picker's quick times.
  public var tod: [String: SnoozeSetEntry]
  /// the newest custom pick, or nil.
  public var lastCustom: SnoozeLastCustom?
  /// lifetime counts per pick log key (see `SnoozeSuggest.pickLogKey`).
  public var picks: [String: Int]

  /// make a partition from its fields.
  public init(
    deviceId: String, sets: [String: SnoozeSetEntry] = [:], tod: [String: SnoozeSetEntry] = [:],
    lastCustom: SnoozeLastCustom? = nil, picks: [String: Int] = [:]
  ) {
    self.deviceId = deviceId
    self.sets = sets
    self.tod = tod
    self.lastCustom = lastCustom
    self.picks = picks
  }
}

/// the quick-time slot a commit credited and its entry before.
public struct SnoozeTodUndo: Sendable, Hashable {
  /// the `HHMM` slot.
  public let slot: String
  /// its entry before the commit, nil when it had none.
  public let prev: SnoozeSetEntry?
}

/// the pick log key a commit counted and its count before.
public struct SnoozePickUndo: Sendable, Hashable {
  /// the pick log key.
  public let key: String
  /// its count before the commit, nil when it had none.
  public let prev: Int?
}

/// everything a commit changed, so undo can restore it exactly.
public struct SnoozeCommitUndoSnapshot: Sendable, Hashable {
  /// the set the commit bumped, or nil when no key matched.
  public let setId: String?
  /// that set's entry before, nil when it had none.
  public let prevSet: SnoozeSetEntry?
  /// every other set the commit took votes from, as it was.
  public let nearbySets: [String: SnoozeSetEntry]
  /// every other quick-time slot the commit took votes from, as it was.
  public let nearbyTod: [String: SnoozeSetEntry]
  /// the quick-time slot credited, or nil when none was.
  public let tod: SnoozeTodUndo?
  /// the last custom pick before.
  public let prevLastCustom: SnoozeLastCustom?
  /// the pick logged, or nil when none was.
  public let pick: SnoozePickUndo?
}

/// a commit's next state and what undoing it restores.
public struct SnoozeCommitResult: Sendable, Hashable {
  /// the partition after the commit.
  public let next: SnoozeDevicePartition
  /// what undo restores.
  public let undoSnapshot: SnoozeCommitUndoSnapshot
}

/// a suggestion row's icon.
public enum SnoozeRowIcon: String, Sendable, Hashable, Codable {
  /// some hours from now.
  case offset
  /// later today, by day.
  case todayDay
  /// later today, in the evening or night.
  case todayNight
  /// tomorrow.
  case tomorrow
  /// many days out.
  case days
  /// a day this week or next.
  case weekday
  /// a day of the month.
  case monthly
}

/// one snooze suggestion row.
public struct SnoozeRow: Sendable, Hashable {
  /// where it snoozes to, epoch milliseconds.
  public let time: Int64
  /// the label without its time, for layouts that show the time in its own column.
  public let text: String
  /// its icon.
  public let icon: SnoozeRowIcon
  /// the key it came from, passed back to `commit` as `pickedKey`.
  public let keyId: String
  /// its learned weight.
  public let score: Double

  /// make a row from its fields.
  public init(time: Int64, text: String, icon: SnoozeRowIcon, keyId: String, score: Double) {
    self.time = time
    self.text = text
    self.icon = icon
    self.keyId = keyId
    self.score = score
  }
}

/// the "Last" row: the newest custom time and its label.
public struct SnoozeLastRow: Sendable, Hashable {
  /// where it snoozes to, epoch milliseconds.
  public let time: Int64
  /// its label, such as "Last · Tomorrow morning".
  public let text: String
}

/// a custom-picker quick button: a learned clock time.
public struct SnoozeQuickTime: Sendable, Hashable {
  /// minutes after local midnight.
  public let clockMinutes: Int
  /// its learned weight.
  public let weight: Double
}

/// a part of the day a label names.
public enum SnoozeBucket: String, Sendable, Hashable, Codable {
  /// 05:00 to 11:59.
  case morning
  /// 12:00 to 16:59.
  case afternoon
  /// 17:00 to 20:59.
  case evening
  /// 21:00 to 04:59.
  case night
}

/// how a label names a target's day.
public enum SnoozeDayPhrase: String, Sendable, Hashable, Codable {
  /// today.
  case today
  /// tomorrow.
  case tomorrow
  /// "In 16 days".
  case inDays
  /// "In 3 weeks".
  case inWeeks
  /// "This Friday".
  case this
  /// "Next Friday".
  case next
  /// a day of the month or a count of months.
  case calendar
}

/// a target's day phrase, its distance in days from today and its ISO weekday.
public struct SnoozeDayPhraseInfo: Sendable, Hashable {
  /// the phrase.
  public let phrase: SnoozeDayPhrase
  /// calendar days from today to the target's snooze day, never negative.
  public let dist: Int
  /// ISO weekday of the target's snooze day, Monday 1 to Sunday 7.
  public let weekday: Int
}

/// a label's text, time and whether the time goes in parentheses.
public struct SnoozeLabelParts: Sendable, Hashable {
  /// the label without its time.
  public let text: String
  /// the time, `HH:mm`.
  public let time: String
  /// whether the time goes in parentheses rather than after a comma.
  public let parenthesized: Bool
}

/// learned snooze suggestions (`shared/src/snooze-suggest.ts`).
///
/// keys a commit matches, decayed counts, the greedy ranking, quick times and labels. Every rule
/// reads `timeZone` as the device's.
public enum SnoozeSuggest {
  private static let dayMs: Int64 = 86_400_000
  private static let hourMs: Int64 = 3_600_000
  private static let minuteMs: Int64 = 60_000
  /// half-life of quick-time counts, in days.
  public static let todHalfLifeDays = 21
  // a set's half-life grows with how far ahead it points; a simulation of snooze habits picked
  // these.
  private static let setHalfLifeBaseDays = 21
  private static let setHalfLifePerDay = 2
  private static let setHalfLifeMaxDays = 90
  private static let slotMinutes = 5
  private static let quickTimesMax = 4
  private static let scoreEps = 1e-9
  // a key must resolve at least this far ahead of now.
  private static let minLeadMs = minuteMs
  // a time this far from a pick gives way by half.
  private static let nearbyHalfDistanceMinutes = 30.0
  private static let littleWhileMaxHours = 3
  /// rows the snooze menu shows.
  public static let shownRows = 5
  /// rows the greedy ranking goes to.
  public static let deepRows = 20
  /// smallest live weight a key needs to be offered.
  public static let defaultFloor = 0.05

  private static let weekdayNames = [
    "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
  ]

  private static let todayBucketText: [SnoozeBucket: String] = [
    .morning: "This morning", .afternoon: "This afternoon", .evening: "This evening",
    .night: "Tonight",
  ]

  /// whether a key is well formed (TS `KEY_RE`).
  public static func isKey(_ keyId: String) -> Bool {
    keyId.wholeMatch(
      of:
        #/
        (D(0|[1-9]\d*)|W[1-4]|Wd[1-7]|Wn[1-7]|Dom([1-9]|[12]\d|3[01])|DomL[1-3]?|Mo[1-3])
        (@([01]\d|2[0-3])[0-5][05]|_h([0-9]|1[0-2]))
        /#) != nil
  }

  /// whether a quick-time slot is a well-formed `HHMM` on a 5-minute mark (TS `SLOT_RE`).
  public static func isSlot(_ slot: String) -> Bool {
    slot.wholeMatch(of: /([01]\d|2[0-3])[0-5][05]/) != nil
  }

  /// whether a pick log key is a rank 1 to 20 or `none` (TS `PICK_RE`).
  public static func isPickKey(_ key: String) -> Bool {
    key.wholeMatch(of: /([1-9]|1\d|20|none)/) != nil
  }

  /// an empty partition for a device.
  public static func emptyPartition(_ deviceId: String) -> SnoozeDevicePartition {
    SnoozeDevicePartition(deviceId: deviceId)
  }

  /// the part of the day `minsSince0500` minutes after 05:00 falls in.
  public static func bucketOf(_ minsSince0500: Int) -> SnoozeBucket {
    if minsSince0500 < 420 {
      .morning
    } else if minsSince0500 < 720 {
      .afternoon
    } else if minsSince0500 < 960 {
      .evening
    } else {
      .night
    }
  }

  /// the `HHMM` wall-clock slot of `epoch`, rounded to 5 minutes but never past the snooze day's
  /// 04:55.
  public static func slotOf(_ epoch: Int64, timeZone: TimeZone = .current) -> String {
    let clock = WallClock(timeZone: timeZone)
    let slot = min(
      1440 - slotMinutes,
      WallClock.roundToInt(Double(minutesSince0500(epoch, clock)) / Double(slotMinutes))
        * slotMinutes)
    let clockMinutes = (slot + 300) % 1440
    return Format.zeroPad(clockMinutes / 60) + Format.zeroPad(clockMinutes % 60)
  }

  /// all keys a commit from `at` to `target` matches, such as `["D0@0900", "Wd1@0900"]`.
  public static func extractKeys(_ at: Int64, _ target: Int64, timeZone: TimeZone = .current)
    -> [String]
  {
    let clock = WallClock(timeZone: timeZone)
    let slot = slotOf(target, timeZone: timeZone)
    let timedKeys = clockRulesFor(at, target, slotClockMinutes(slot), clock).map { rule in
      "\(rule)@\(slot)"
    }

    // whole days on the wall clock, then hours as elapsed time: the inverse of resolveKey.
    let wallMin = WallClock.roundToInt(
      Double(clock.naive(target) - clock.naive(at)) / Double(minuteMs))
    let daysEffective = WallClock.roundToInt(Double(wallMin) / 1440)
    let base = clock.addDays(at, daysEffective)
    let deltaMin = WallClock.roundToInt(Double(target - base) / Double(minuteMs))
    let hours = WallClock.roundToInt(Double(deltaMin) / 60)

    var offsetKeys: [String] = []
    // an offset that crosses into the next snooze day is really a clock time there.
    if hours >= 0 && hours <= 12
      && snoozeDay(base, clock) == snoozeDay(target, clock)
    {
      offsetKeys = offsetRulesFor(at, base, clock)
        .filter { rule in !(rule == "D0" && hours == 0) }
        .map { rule in "\(rule)_h\(hours)" }
    }
    return timedKeys + offsetKeys
  }

  /// whether a key names a clock time rather than an hours offset.
  public static func isTimedKey(_ keyId: String) -> Bool {
    keyId.contains("@")
  }

  /// half-life in days of a set's counts.
  public static func setHalfLifeDays(_ setId: String) -> Int {
    keysHalfLifeDays(splitSetId(setId))
  }

  /// a set's id: its keys sorted and joined, so the same keys always name the same set.
  public static func canonicalSetId(_ keys: [String]) -> String {
    keys.sorted(by: JavaScriptText.precedes).joined(separator: "__")
  }

  /// the keys of a set id.
  public static func splitSetId(_ setId: String) -> [String] {
    setId.components(separatedBy: "__")
  }

  /// the quick-time slot a commit credits: none for same-day snoozes or hours-offset picks.
  public static func quickTimeSlot(
    _ at: Int64, _ target: Int64, _ source: SnoozeSource, _ pickedKey: String?,
    timeZone: TimeZone = .current
  ) -> String? {
    let clock = WallClock(timeZone: timeZone)
    if snoozeDay(target, clock) == snoozeDay(at, clock) {
      return nil
    } else if source == .suggestion, let pickedKey, !isTimedKey(pickedKey) {
      return nil
    } else {
      return slotOf(target, timeZone: timeZone)
    }
  }

  /// learn a snooze from `at` to `target`: bump its set and quick-time slot, take votes from times
  /// near it, note a custom pick and count `pickLog`; the result says how to undo it.
  public static func commit(
    _ partition: SnoozeDevicePartition, _ at: Int64, _ target: Int64, _ source: SnoozeSource,
    _ pickedKey: String? = nil, _ pickLog: String? = nil, timeZone: TimeZone = .current
  ) -> SnoozeCommitResult {
    let clock = WallClock(timeZone: timeZone)
    let keys = extractKeys(at, target, timeZone: timeZone)

    var nextSets = partition.sets
    var undoSetId: String?
    var prevSet: SnoozeSetEntry?
    if !keys.isEmpty {
      let setId = canonicalSetId(keys)
      let prev = partition.sets[setId]
      prevSet = prev
      let decayed =
        prev.map { entry in decay(entry.count, at - entry.bumpedAt, keysHalfLifeDays(keys)) } ?? 0
      nextSets[setId] = SnoozeSetEntry(count: decayed + 1, bumpedAt: at)
      undoSetId = setId
    }
    var nearbySets: [String: SnoozeSetEntry] = [:]
    let targetTime = slotTime(target, clock)
    takeVotes(
      &nextSets,
      { setId in setId == undoSetId ? 0 : nearbySetShare(setId, at, targetTime, timeZone) },
      &nearbySets)

    var nextTod = partition.tod
    var undoTod: SnoozeTodUndo?
    var nearbyTod: [String: SnoozeSetEntry] = [:]
    if let slot = quickTimeSlot(at, target, source, pickedKey, timeZone: timeZone) {
      let prev = partition.tod[slot]
      let decayed =
        prev.map { entry in decay(entry.count, at - entry.bumpedAt, todHalfLifeDays) } ?? 0
      nextTod[slot] = SnoozeSetEntry(count: decayed + 1, bumpedAt: at)
      undoTod = SnoozeTodUndo(slot: slot, prev: prev)
      let credited = slotClockMinutes(slot)
      takeVotes(
        &nextTod,
        { other in
          other == slot
            ? 0 : nearbyShare(Double(clockDistance(slotClockMinutes(other), credited)))
        },
        &nearbyTod)
    }

    let lastCustom =
      source == .custom ? SnoozeLastCustom(target: target, at: at) : partition.lastCustom

    var nextPicks = partition.picks
    var undoPick: SnoozePickUndo?
    if let pickLog {
      let prev = partition.picks[pickLog]
      nextPicks[pickLog] = (prev ?? 0) + 1
      undoPick = SnoozePickUndo(key: pickLog, prev: prev)
    }

    return SnoozeCommitResult(
      next: SnoozeDevicePartition(
        deviceId: partition.deviceId, sets: nextSets, tod: nextTod, lastCustom: lastCustom,
        picks: nextPicks),
      undoSnapshot: SnoozeCommitUndoSnapshot(
        setId: undoSetId, prevSet: prevSet, nearbySets: nearbySets, nearbyTod: nearbyTod,
        tod: undoTod, prevLastCustom: partition.lastCustom, pick: undoPick))
  }

  /// undo a commit: restore exactly what `snapshot` says it changed.
  public static func undoCommit(
    _ partition: SnoozeDevicePartition, _ snapshot: SnoozeCommitUndoSnapshot
  ) -> SnoozeDevicePartition {
    var sets = partition.sets.merging(snapshot.nearbySets) { _, restored in restored }
    if let setId = snapshot.setId {
      sets[setId] = snapshot.prevSet
    }
    var tod = partition.tod.merging(snapshot.nearbyTod) { _, restored in restored }
    if let undoTod = snapshot.tod {
      tod[undoTod.slot] = undoTod.prev
    }
    var picks = partition.picks
    if let pick = snapshot.pick {
      picks[pick.key] = pick.prev
    }
    return SnoozeDevicePartition(
      deviceId: partition.deviceId, sets: sets, tod: tod, lastCustom: snapshot.prevLastCustom,
      picks: picks)
  }

  /// where a key points from `now`, epoch milliseconds, or nil if it can't happen (an offset off
  /// its day, or less than a minute out).
  public static func resolveKey(_ keyId: String, _ now: Int64, timeZone: TimeZone = .current)
    -> Int64?
  {
    let clock = WallClock(timeZone: timeZone)
    guard let key = parseKey(keyId) else { return nil }
    let epoch: Int64
    switch key {
    case .offset(let dateRule, let hours):
      guard let dayDate = offsetRuleDay(dateRule, now, clock) else { return nil }
      let numDays = WallClock.roundToInt(
        Double(dayDate - snoozeDay(now, clock)) / Double(dayMs))
      // calendar days first (DST-safe), then the hours as elapsed time.
      let base = clock.addDays(now, numDays)
      epoch = snapTo5Min(base + Int64(hours) * hourMs)
      if snoozeDay(epoch, clock) != clock.dateOnly(dayDate) { return nil }
    case .timed(let dateRule, let clockMinutes):
      let anchor = firstHitDay(clockMinutes, now, clock)
      guard let day = clockRuleDay(dateRule, anchor, now, clock) else { return nil }
      epoch = onSnoozeDay(day, clockMinutes, clock)
    }
    return epoch <= now + minLeadMs ? nil : epoch
  }

  /// rows in greedy selection order (each pick discounts keys near its time), so a row's index is
  /// its rank; the menu shows the first `shownRows` (see `rank`).
  public static func rankDeep(
    _ partitions: [SnoozeDevicePartition], _ now: Int64, _ count: Int = deepRows,
    floor: Double = defaultFloor, timeZone: TimeZone = .current
  ) -> [SnoozeRow] {
    var liveSets: [String: Double] = [:]
    var setOrder: [String] = []
    var resolved: [String: Int64] = [:]
    for part in partitions {
      for setId in part.sets.keys.sorted(by: JavaScriptText.precedes) {
        guard let entry = part.sets[setId] else { continue }
        if liveSets[setId] == nil { setOrder.append(setId) }
        let live = decay(entry.count, now - entry.bumpedAt, setHalfLifeDays(setId))
        liveSets[setId, default: 0] += live
        for key in splitSetId(setId) where resolved[key] == nil {
          if let time = resolveKey(key, now, timeZone: timeZone) { resolved[key] = time }
        }
      }
    }

    var available = Set(setOrder)
    var discounts: [String: Double] = [:]
    var rows: [SnoozeRow] = []

    while rows.count < count {
      var aggregate: [String: Double] = [:]
      var aggregateOrder: [String] = []
      for setId in setOrder where available.contains(setId) {
        let live = liveSets[setId] ?? 0
        if live <= 0 { continue }
        for key in splitSetId(setId) where resolved[key] != nil {
          if aggregate[key] == nil { aggregateOrder.append(key) }
          aggregate[key, default: 0] += live
        }
      }

      var best: (key: String, time: Int64, score: Double, net: Double)?
      for key in aggregateOrder {
        let score = aggregate[key] ?? 0
        if score <= floor { continue }
        let net = max(0, score - (discounts[key] ?? 0))
        let time = resolved[key] ?? 0
        if let current = best {
          let wins = outranks(
            net: net, score: score, otherNet: current.net, otherScore: current.score
          ) {
            betterTie(key, time, current.key, current.time, now, timeZone)
          }
          if wins { best = (key, time, score, net) }
        } else {
          best = (key, time, score, net)
        }
      }
      guard let picked = best else { break }
      for (key, time) in resolved {
        discounts[key, default: 0] += nearbyDiscount(
          picked.score, Double(time - picked.time) / Double(minuteMs))
      }

      var spent: Set<String> = [picked.key]
      for key in aggregateOrder where resolved[key] == picked.time {
        spent.insert(key)
      }

      rows.append(
        SnoozeRow(
          time: picked.time,
          text: labelParts(picked.key, picked.time, now, timeZone: timeZone).text,
          icon: rowIcon(picked.key, picked.time, now, timeZone: timeZone), keyId: picked.key,
          score: picked.score))

      for setId in setOrder where available.contains(setId) {
        if splitSetId(setId).contains(where: { member in spent.contains(member) }) {
          available.remove(setId)
        }
      }
    }
    return rows
  }

  /// the menu's rows: the first `count` of the greedy order, in time order.
  public static func shownRows(_ deep: [SnoozeRow], _ count: Int = shownRows) -> [SnoozeRow] {
    Array(deep.prefix(count)).enumerated()
      .sorted { left, right in
        left.element.time != right.element.time
          ? left.element.time < right.element.time : left.offset < right.offset
      }
      .map(\.element)
  }

  /// the snooze menu's rows: `rankDeep` cut to `count`, in time order.
  public static func rank(
    _ partitions: [SnoozeDevicePartition], _ now: Int64, _ count: Int = shownRows,
    floor: Double = defaultFloor, timeZone: TimeZone = .current
  ) -> [SnoozeRow] {
    shownRows(rankDeep(partitions, now, count, floor: floor, timeZone: timeZone), count)
  }

  /// the 1-based greedy rank of the deep row landing on the minute of `target`, else "none".
  public static func pickLogKey(_ deep: [SnoozeRow], _ target: Int64) -> String {
    let minute = target.floorDivided(by: minuteMs)
    if let index = deep.firstIndex(where: { row in row.time.floorDivided(by: minuteMs) == minute })
    {
      return "\(index + 1)"
    } else {
      return "none"
    }
  }

  /// the "Last" row: the newest custom pick across partitions, if still ahead and no row lands at
  /// exactly its time.
  public static func lastRow(
    _ partitions: [SnoozeDevicePartition], _ now: Int64, _ rows: [SnoozeRow],
    timeZone: TimeZone = .current
  ) -> SnoozeLastRow? {
    var best: SnoozeLastCustom?
    for part in partitions {
      if let last = part.lastCustom, best.map({ current in last.at > current.at }) ?? true {
        best = last
      }
    }
    guard let best, best.target > now else { return nil }
    let target = best.target
    if rows.contains(where: { row in row.time == target }) {
      return nil
    } else {
      return SnoozeLastRow(
        time: target, text: "Last · \(lastDayText(target, now, timeZone: timeZone))")
    }
  }

  /// up to four learned clock times, picked greedily with the same nearby discount as rows,
  /// returned in clock order.
  public static func quickTimes(
    _ partitions: [SnoozeDevicePartition], _ now: Int64, floor: Double = defaultFloor
  ) -> [SnoozeQuickTime] {
    var weights: [Int: Double] = [:]
    for part in partitions {
      for (slot, entry) in part.tod where isSlot(slot) {
        let clockMinutes = slotClockMinutes(slot)
        weights[clockMinutes, default: 0] += decay(
          entry.count, now - entry.bumpedAt, todHalfLifeDays)
      }
    }
    func sinceDayStart(_ clockMinutes: Int) -> Int { (clockMinutes - 300 + 1440) % 1440 }
    var discounts: [Int: Double] = [:]
    var out: [SnoozeQuickTime] = []
    while out.count < quickTimesMax {
      var best: (clockMinutes: Int, weight: Double, net: Double)?
      for clockMinutes in weights.keys.sorted() {
        let weight = weights[clockMinutes] ?? 0
        if weight <= floor { continue }
        let net = max(0, weight - (discounts[clockMinutes] ?? 0))
        if let current = best {
          let wins = outranks(
            net: net, score: weight, otherNet: current.net, otherScore: current.weight
          ) { sinceDayStart(clockMinutes) < sinceDayStart(current.clockMinutes) }
          if wins { best = (clockMinutes, weight, net) }
        } else {
          best = (clockMinutes, weight, net)
        }
      }
      guard let picked = best else { break }
      out.append(SnoozeQuickTime(clockMinutes: picked.clockMinutes, weight: picked.weight))
      weights[picked.clockMinutes] = nil
      for clockMinutes in weights.keys {
        discounts[clockMinutes, default: 0] += nearbyDiscount(
          picked.weight, Double(clockDistance(clockMinutes, picked.clockMinutes)))
      }
    }
    return out.sorted { left, right in left.clockMinutes < right.clockMinutes }
  }

  /// `clockMinutes` on the calendar date `dateYmd` (`YYYY-MM-DD`), exactly as typing that time
  /// would give; nil when it isn't a date.
  public static func quickTimeEpoch(
    _ dateYmd: String, _ clockMinutes: Int, timeZone: TimeZone = .current
  ) -> Int64? {
    guard let match = dateYmd.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})/),
      let year = Int(match.1), let month = Int(match.2), let day = Int(match.3)
    else { return nil }
    return WallClock(timeZone: timeZone).make(
      year, month - 1, day, clockMinutes / 60, clockMinutes % 60)
  }

  /// the first :00, :15, :30 or :45 strictly after `clockMinutes` (minutes after local
  /// midnight); wraps past midnight.
  public static func nextQuarterHour(_ clockMinutes: Int) -> Int {
    ((clockMinutes / 15 + 1) * 15) % 1440
  }

  /// the calendar date (`YYYY-MM-DD`) the custom picker opens on at `now`: today, unless the next
  /// quarter hour wraps past midnight, so the picker opens on a time that's still ahead.
  public static func defaultCustomDate(_ now: Int64, timeZone: TimeZone = .current) -> String {
    let clock = WallClock(timeZone: timeZone)
    let local = clock.fields(now)
    let clockMinutes = local.hour * 60 + local.minute
    let day = nextQuarterHour(clockMinutes) <= clockMinutes ? clock.addDays(now, 1) : now
    let shown = clock.fields(day)
    return String(format: "%04d-%02d-%02d", shown.year, shown.month + 1, shown.day)
  }

  /// the clock time (minutes after local midnight) the custom picker's clock opens on for the
  /// date `dateYmd`: the strongest of `quickTimes` while still ahead of `now` that day, else the
  /// next quarter hour after `now`.
  public static func customClockMinutes(
    _ quickTimes: [SnoozeQuickTime], dateYmd: String, now: Int64, timeZone: TimeZone = .current
  ) -> Int {
    if let best = quickTimes.max(by: { left, right in left.weight < right.weight }),
      let epoch = quickTimeEpoch(dateYmd, best.clockMinutes, timeZone: timeZone), epoch > now
    {
      return best.clockMinutes
    } else {
      let local = WallClock(timeZone: timeZone).fields(now)
      return nextQuarterHour(local.hour * 60 + local.minute)
    }
  }

  /// format a time as 24-hour `HH:mm`.
  public static func formatClock(_ epoch: Int64, timeZone: TimeZone = .current) -> String {
    TimeFormat.formatClock(epoch, timeZone: timeZone)
  }

  /// how a label names `resolved`'s day seen at `now`: "today" is the calendar day, but the
  /// target's day follows the 05:00 rule, so 09:00 seen at 04:50 is "this morning".
  public static func dayPhraseOf(
    _ dateRule: String, _ resolved: Int64, _ now: Int64, timeZone: TimeZone = .current
  ) -> SnoozeDayPhraseInfo {
    let clock = WallClock(timeZone: timeZone)
    let targetDay = snoozeDay(resolved, clock)
    let dist = max(
      0, WallClock.roundToInt(Double(targetDay - clock.dateOnly(now)) / Double(dayMs)))
    let weekday = isoDow(targetDay, clock)
    let family = familyOf(dateRule)
    let phrase: SnoozeDayPhrase
    if dist == 1 {
      phrase = .tomorrow
    } else if family == .dom || family == .domL || family == .month {
      phrase = .calendar
    } else if dist == 0 {
      phrase = .today
    } else if dist <= 7 {
      phrase = .this
    } else if dist <= 14 {
      phrase = .next
    } else if dist % 7 == 0 && dist <= 28 {
      phrase = .inWeeks
    } else {
      phrase = .inDays
    }
    return SnoozeDayPhraseInfo(phrase: phrase, dist: dist, weekday: weekday)
  }

  /// a row's label in parts: its text, its time and whether the time is parenthesized.
  public static func labelParts(
    _ keyId: String, _ resolvedEpoch: Int64, _ now: Int64, timeZone: TimeZone = .current
  ) -> SnoozeLabelParts {
    let clock = WallClock(timeZone: timeZone)
    let time = formatClock(resolvedEpoch, timeZone: timeZone)
    guard let key = parseKey(keyId) else {
      return SnoozeLabelParts(text: "", time: time, parenthesized: false)
    }
    switch key {
    case .offset(let dateRule, let hours):
      if dateRule == "D0" {
        let text = hours <= littleWhileMaxHours ? "In a little while" : "Much later"
        return SnoozeLabelParts(text: text, time: time, parenthesized: true)
      }
      let text = dateLabelPart(dateRule, resolvedEpoch, now, timeZone).text
      return hours == 0
        ? SnoozeLabelParts(text: "\(text), same time", time: time, parenthesized: true)
        : SnoozeLabelParts(text: text, time: time, parenthesized: false)
    case .timed(let dateRule, _):
      let region = bucketOf(minutesSince0500(resolvedEpoch, clock))
      let phrase = dayPhraseOf(dateRule, resolvedEpoch, now, timeZone: timeZone).phrase
      if phrase == .today {
        return SnoozeLabelParts(
          text: todayBucketText[region] ?? "", time: time, parenthesized: false)
      }
      let part = dateLabelPart(dateRule, resolvedEpoch, now, timeZone)
      return SnoozeLabelParts(
        text: part.adjectival ? "\(part.text) \(region.rawValue)" : part.text, time: time,
        parenthesized: false)
    }
  }

  /// a row's full label, such as "Tomorrow morning, 08:00" or "In a little while (13:00)".
  public static func labelFor(
    _ keyId: String, _ resolvedEpoch: Int64, _ now: Int64, timeZone: TimeZone = .current
  ) -> String {
    let parts = labelParts(keyId, resolvedEpoch, now, timeZone: timeZone)
    return parts.parenthesized ? "\(parts.text) (\(parts.time))" : "\(parts.text), \(parts.time)"
  }

  /// a row's icon from its key and resolved time.
  public static func rowIcon(
    _ keyId: String, _ resolvedEpoch: Int64, _ now: Int64, timeZone: TimeZone = .current
  ) -> SnoozeRowIcon {
    guard let key = parseKey(keyId), case .timed(let dateRule, _) = key else { return .offset }
    let clock = WallClock(timeZone: timeZone)
    let dist = dayPhraseOf(dateRule, resolvedEpoch, now, timeZone: timeZone).dist
    let family = familyOf(dateRule)
    if dist == 0 {
      let region = bucketOf(minutesSince0500(resolvedEpoch, clock))
      return region == .morning || region == .afternoon ? .todayDay : .todayNight
    } else if dist == 1 {
      return .tomorrow
    } else if (family == .days || family == .weeks) && dist >= 15 {
      return .days
    } else if family == .weekday || family == .nextWeekday || family == .days
      || family == .weeks
    {
      return .weekday
    } else {
      return .monthly
    }
  }

  private enum Family {
    /// `D<n>`.
    case days
    /// `W<n>`.
    case weeks
    /// `Wd<n>`.
    case weekday
    /// `Wn<n>`.
    case nextWeekday
    /// `Dom<n>`, `DomL1` to `DomL3`.
    case dom
    /// `DomL`.
    case domL
    /// `Mo<n>`.
    case month
  }

  private enum ParsedKey {
    case timed(dateRule: String, clockMinutes: Int)
    case offset(dateRule: String, hours: Int)

    var dateRule: String {
      switch self {
      case .timed(let dateRule, _), .offset(let dateRule, _): dateRule
      }
    }
  }

  private static func parseKey(_ keyId: String) -> ParsedKey? {
    if let at = keyId.firstIndex(of: "@") {
      return .timed(
        dateRule: String(keyId[..<at]),
        clockMinutes: slotClockMinutes(String(keyId[keyId.index(after: at)...])))
    } else if let offset = keyId.range(of: "_h"), let hours = Int(keyId[offset.upperBound...]) {
      return .offset(dateRule: String(keyId[..<offset.lowerBound]), hours: hours)
    } else {
      return nil
    }
  }

  private static func familyOf(_ dateRule: String) -> Family {
    if dateRule == "DomL" {
      .domL
    } else if dateRule.hasPrefix("Dom") {
      .dom
    } else if dateRule.hasPrefix("Mo") {
      .month
    } else if dateRule.hasPrefix("Wd") {
      .weekday
    } else if dateRule.hasPrefix("Wn") {
      .nextWeekday
    } else if dateRule.hasPrefix("W") {
      .weeks
    } else {
      .days
    }
  }

  private static func numOf(_ dateRule: String) -> Int {
    let digits = dateRule.reversed().prefix(while: { character in
      character.isASCII && character.isNumber
    })
    return Int(String(digits.reversed())) ?? 0
  }

  private static func slotClockMinutes(_ slot: String) -> Int {
    (Int(slot.prefix(2)) ?? 0) * 60 + (Int(slot.dropFirst(2)) ?? 0)
  }

  /// the calendar date of `epoch` shifted so the day runs 05:00 to 04:59.
  private static func snoozeDay(_ epoch: Int64, _ clock: WallClock) -> Int64 {
    let local = clock.fields(epoch)
    return clock.dateOnly(
      clock.make(local.year, local.month, local.day, local.hour - 5, local.minute))
  }

  private static func minutesSince0500(_ epoch: Int64, _ clock: WallClock) -> Int {
    let local = clock.fields(epoch)
    let minutes = local.hour * 60 + local.minute
    return ((minutes - 300) % 1440 + 1440) % 1440
  }

  /// the first date strictly after `from` that `dayIn` picks in its month; a month where it gives
  /// no day is skipped.
  private static func nextMonthDay(
    _ from: Int64, _ clock: WallClock, _ dayIn: (Int, Int) -> Int?
  ) -> Int64 {
    let start = clock.fields(from)
    var monthOffset = 0
    while true {
      let month = clock.fields(clock.make(start.year, start.month + monthOffset, 1))
      monthOffset += 1
      guard let day = dayIn(month.year, month.month) else { continue }
      let candidate = clock.make(month.year, month.month, day)
      if clock.dateOnly(candidate) > clock.dateOnly(from) { return candidate }
    }
  }

  /// the next date a day-of-month rule (Dom1 to Dom31, DomL, DomL1 to DomL3) names strictly after
  /// `from`.
  private static func nextDomRule(_ dateRule: String, _ from: Int64, _ clock: WallClock) -> Int64 {
    if let fromEnd = dateRule.wholeMatch(of: /DomL([1-3]?)/) {
      let back = Int(fromEnd.1) ?? 0
      return nextMonthDay(from, clock) { year, month in WallClock.daysInMonth(year, month) - back }
    } else {
      let day = numOf(dateRule)
      return nextMonthDay(from, clock) { year, month in
        day <= WallClock.daysInMonth(year, month) ? day : nil
      }
    }
  }

  private static func addMonthsClamped(_ from: Int64, _ months: Int, _ clock: WallClock) -> Int64 {
    let local = clock.fields(from)
    let targetMonth = local.month + months
    return clock.make(
      local.year, targetMonth, min(local.day, WallClock.daysInMonth(local.year, targetMonth)))
  }

  /// ISO weekday: Monday 1 to Sunday 7.
  private static func isoDow(_ epoch: Int64, _ clock: WallClock) -> Int {
    let weekday = clock.fields(epoch).weekday
    return weekday == 0 ? 7 : weekday
  }

  private static func nextWeekdayInRange(
    _ from: Int64, _ dow: Int, _ minDays: Int, _ maxDays: Int, _ clock: WallClock
  ) -> Int64? {
    for days in minDays...maxDays {
      let candidate = clock.addDays(from, days)
      if isoDow(candidate, clock) == dow { return candidate }
    }
    return nil
  }

  private static func daysBetween(_ from: Int64, _ to: Int64) -> Int {
    WallClock.roundToInt(Double(to - from) / Double(dayMs))
  }

  /// the date rules an hour offset from `at` can use to reach the snooze day of `base`.
  private static func offsetRulesFor(_ at: Int64, _ base: Int64, _ clock: WallClock) -> [String] {
    let days = daysBetween(snoozeDay(at, clock), snoozeDay(base, clock))
    if days < 0 { return [] }
    var rules = ["D\(days)"]
    if days == 7 || days == 14 || days == 21 || days == 28 { rules.append("W\(days / 7)") }
    let dow = isoDow(snoozeDay(base, clock), clock)
    if days >= 1 && days <= 7 { rules.append("Wd\(dow)") }
    if days >= 8 && days <= 14 { rules.append("Wn\(dow)") }
    return rules
  }

  /// the snooze day an hour offset's date rule points to, counted from today's snooze day.
  private static func offsetRuleDay(_ dateRule: String, _ now: Int64, _ clock: WallClock)
    -> Int64?
  {
    let today = snoozeDay(now, clock)
    let num = numOf(dateRule)
    switch familyOf(dateRule) {
    case .days: return clock.addDays(today, num)
    case .weeks: return clock.addDays(today, num * 7)
    case .weekday: return nextWeekdayInRange(today, num, 1, 7, clock)
    case .nextWeekday: return nextWeekdayInRange(today, num, 8, 14, clock)
    default: return nil
    }
  }

  /// `clockMinutes` on snooze day `day`, as wall-clock minutes past 05:00 so a night time keeps
  /// its clock reading across DST.
  private static func onSnoozeDay(_ day: Int64, _ clockMinutes: Int, _ clock: WallClock) -> Int64 {
    let local = clock.fields(day)
    return clock.make(local.year, local.month, local.day, 5, (clockMinutes - 300 + 1440) % 1440)
  }

  /// the snooze day of the first `clockMinutes` at least a minute after `from`.
  private static func firstHitDay(_ clockMinutes: Int, _ from: Int64, _ clock: WallClock)
    -> Int64
  {
    var day = snoozeDay(from, clock)
    while onSnoozeDay(day, clockMinutes, clock) <= from + minLeadMs {
      day = clock.addDays(day, 1)
    }
    return day
  }

  /// the snooze day a clock key's date rule names.
  ///
  /// days and weeks count from `anchor` (its first hit), months from the snooze day of `now`.
  private static func clockRuleDay(
    _ dateRule: String, _ anchor: Int64, _ now: Int64, _ clock: WallClock
  ) -> Int64? {
    let num = numOf(dateRule)
    switch familyOf(dateRule) {
    case .days: return clock.addDays(anchor, num)
    case .weeks: return clock.addDays(anchor, num * 7)
    case .weekday: return nextWeekdayInRange(anchor, num, 0, 6, clock)
    case .nextWeekday: return nextWeekdayInRange(anchor, num, 7, 13, clock)
    case .dom, .domL: return nextDomRule(dateRule, clock.addDays(anchor, -1), clock)
    case .month: return addMonthsClamped(snoozeDay(now, clock), num, clock)
    }
  }

  /// every date rule whose clock key, resolved at `at`, lands on the slot of `target`.
  private static func clockRulesFor(
    _ at: Int64, _ target: Int64, _ clockMinutes: Int, _ clock: WallClock
  ) -> [String] {
    let anchor = firstHitDay(clockMinutes, at, clock)
    let targetDay = snoozeDay(target, clock)
    let days = daysBetween(anchor, targetDay)
    if days < 0 { return [] }
    if clock.dateOnly(targetDay) == clock.dateOnly(snoozeDay(at, clock)) { return ["D\(days)"] }
    let dow = isoDow(targetDay, clock)
    var candidates = [
      "D\(days)", "Wd\(dow)", "Wn\(dow)", "Dom\(clock.fields(targetDay).day)", "DomL", "DomL1",
      "DomL2", "DomL3",
    ]
    if days % 7 == 0 && days >= 7 && days <= 28 { candidates.append("W\(days / 7)") }
    candidates += ["Mo1", "Mo2", "Mo3"]
    return candidates.filter { rule in
      clockRuleDay(rule, anchor, at, clock).map { day in
        clock.dateOnly(day) == clock.dateOnly(targetDay)
      } ?? false
    }
  }

  /// half-life in days of a set holding `keys`: the base plus a step for each day ahead the set
  /// points (its largest `D<n>`), capped.
  private static func keysHalfLifeDays(_ keys: [String]) -> Int {
    var daysAhead = 0
    for key in keys {
      guard let rule = parseKey(key)?.dateRule else { continue }
      if familyOf(rule) == .days { daysAhead = max(daysAhead, numOf(rule)) }
    }
    return min(setHalfLifeMaxDays, setHalfLifeBaseDays + setHalfLifePerDay * daysAhead)
  }

  private static func decay(_ value: Double, _ elapsedMs: Int64, _ halfLifeDays: Int) -> Double {
    value * pow(2, -Double(elapsedMs) / (Double(halfLifeDays) * Double(dayMs)))
  }

  /// the share of its votes a time `distanceMinutes` from a snoozed-to time loses, and of a pick's
  /// weight it is discounted by.
  private static func nearbyShare(_ distanceMinutes: Double) -> Double {
    pow(2, -abs(distanceMinutes) / nearbyHalfDistanceMinutes)
  }

  /// minutes between two clock times, the short way round midnight.
  private static func clockDistance(_ clockMinutes: Int, _ other: Int) -> Int {
    let apart = abs(clockMinutes - other)
    return min(apart, 1440 - apart)
  }

  /// the instant of the 5-minute slot of `target`, where the commit's own clock keys resolve.
  private static func slotTime(_ target: Int64, _ clock: WallClock) -> Int64 {
    onSnoozeDay(
      snoozeDay(target, clock), slotClockMinutes(slotOf(target, timeZone: clock.timeZone)), clock)
  }

  /// the share of its votes a set loses to a snooze to `targetTime`: the largest among its clock
  /// keys resolved at `at`, none if one lands exactly there.
  private static func nearbySetShare(
    _ setId: String, _ at: Int64, _ targetTime: Int64, _ timeZone: TimeZone
  ) -> Double {
    var share = 0.0
    for key in splitSetId(setId) where isTimedKey(key) {
      guard let time = resolveKey(key, at, timeZone: timeZone) else { continue }
      if time == targetTime { return 0 }
      share = max(share, nearbyShare(Double(time - targetTime) / Double(minuteMs)))
    }
    return share
  }

  /// cuts each entry's count by its `shareOf`, in place; `taken` collects the changed entries as
  /// they were.
  private static func takeVotes(
    _ entries: inout [String: SnoozeSetEntry], _ shareOf: (String) -> Double,
    _ taken: inout [String: SnoozeSetEntry]
  ) {
    for (id, entry) in entries {
      let count = entry.count * (1 - shareOf(id))
      if count != entry.count {
        taken[id] = entry
        entries[id] = SnoozeSetEntry(count: count, bumpedAt: entry.bumpedAt)
      }
    }
  }

  private static func snapTo5Min(_ epoch: Int64) -> Int64 {
    let step = 5 * minuteMs
    return Int64(WallClock.round(Double(epoch) / Double(step))) * step
  }

  // lower wins, after clock time over offset: a day count landing today or tomorrow, then named
  // weekdays, then counted ones, shorter period first, then days of the month.
  private static func tieRank(_ keyId: String, _ time: Int64, _ now: Int64, _ timeZone: TimeZone)
    -> Int
  {
    guard let dateRule = parseKey(keyId)?.dateRule else { return 7 }
    switch familyOf(dateRule) {
    case .days: return dayPhraseOf(dateRule, time, now, timeZone: timeZone).dist <= 1 ? 0 : 4
    case .weekday: return 1
    case .nextWeekday: return 2
    case .weeks: return 5
    case .month: return 6
    case .dom, .domL: return 7
    }
  }

  private static func betterTie(
    _ key: String, _ time: Int64, _ otherKey: String, _ otherTime: Int64, _ now: Int64,
    _ timeZone: TimeZone
  ) -> Bool {
    let timed = isTimedKey(key)
    if timed != isTimedKey(otherKey) { return timed }
    let rank = tieRank(key, time, now, timeZone)
    let otherRank = tieRank(otherKey, otherTime, now, timeZone)
    if rank != otherRank {
      return rank < otherRank
    } else {
      // code-unit order, as web's `<` and Android's String.compareTo.
      return JavaScriptText.precedes(key, otherKey)
    }
  }

  // the platforms sum doubles in different orders, so an exact == could pick different winners.
  private static func sameScore(_ left: Double, _ right: Double) -> Bool {
    abs(left - right) <= scoreEps * max(1, abs(left), abs(right))
  }

  /// how much a pick of `weight` discounts a time `distanceMinutes` away from it.
  private static func nearbyDiscount(_ weight: Double, _ distanceMinutes: Double) -> Double {
    weight * nearbyShare(distanceMinutes)
  }

  /// whether a candidate beats another: higher discounted score, then higher undiscounted score,
  /// then `tie`.
  private static func outranks(
    net: Double, score: Double, otherNet: Double, otherScore: Double, _ tie: () -> Bool
  ) -> Bool {
    if !sameScore(net, otherNet) {
      net > otherNet
    } else if !sameScore(score, otherScore) {
      score > otherScore
    } else {
      tie()
    }
  }

  /// the shortest phrase a ranked row would use for this day, else the date.
  private static func lastDayText(_ target: Int64, _ now: Int64, timeZone: TimeZone) -> String {
    let dist = dayPhraseOf("D1", target, now, timeZone: timeZone).dist
    let rule: String? = dist <= 1 ? "D1" : dist <= 14 ? "Wd1" : nil
    if let rule {
      return labelParts("\(rule)@0000", target, now, timeZone: timeZone).text
    } else {
      let local = WallClock(timeZone: timeZone).fields(target)
      return "\(Format.monthAbbreviations[local.month]) \(local.day)"
    }
  }

  private static func weekdayName(_ isoDow: Int) -> String {
    weekdayNames.indices.contains(isoDow - 1) ? weekdayNames[isoDow - 1] : ""
  }

  private static func ordinal(_ number: Int) -> String {
    let lastTwo = number % 100
    let suffix: String
    if (11...13).contains(lastTwo) {
      suffix = "th"
    } else {
      switch number % 10 {
      case 1: suffix = "st"
      case 2: suffix = "nd"
      case 3: suffix = "rd"
      default: suffix = "th"
      }
    }
    return "\(number)\(suffix)"
  }

  private static func calendarLabelPart(_ dateRule: String, _ resolved: Int64, _ clock: WallClock)
    -> String
  {
    if dateRule == "DomL" { return "End of month" }
    let num = numOf(dateRule)
    if dateRule.hasPrefix("DomL") {
      return "The \(ordinal(clock.fields(snoozeDay(resolved, clock)).day))"
    } else if familyOf(dateRule) == .dom {
      return "The \(ordinal(num))"
    } else {
      return num == 1 ? "In a month" : "In \(num) months"
    }
  }

  private static func dateLabelPart(
    _ dateRule: String, _ resolved: Int64, _ now: Int64, _ timeZone: TimeZone
  ) -> (text: String, adjectival: Bool) {
    let info = dayPhraseOf(dateRule, resolved, now, timeZone: timeZone)
    switch info.phrase {
    case .today: return ("Today", false)
    case .tomorrow: return ("Tomorrow", true)
    case .inDays: return ("In \(info.dist) days", false)
    case .inWeeks: return (info.dist == 7 ? "In a week" : "In \(info.dist / 7) weeks", false)
    case .this: return ("This \(weekdayName(info.weekday))", true)
    case .next: return ("Next \(weekdayName(info.weekday))", true)
    case .calendar:
      return (calendarLabelPart(dateRule, resolved, WallClock(timeZone: timeZone)), false)
    }
  }
}
