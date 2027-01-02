import Foundation

/// a list entry: one thread, or the threads of one user label folded together.
public enum ListEntry<Thread> {
  /// one thread on its own row.
  case thread(Thread)
  /// threads of one label, folded, newest first.
  case group(labelId: String, threads: [Thread])
}

extension ListEntry: Sendable where Thread: Sendable {}
extension ListEntry: Equatable where Thread: Equatable {}
extension ListEntry: Hashable where Thread: Hashable {}

/// folding a list's threads into one row per big user label (`shared/src/label-groups.ts`).
public enum LabelGroups {
  /// fewest threads sharing a user label before they fold into one row.
  public static let minGroupSize = Bundles.minBundleSize

  /// folds threads, newest first, into label groups.
  ///
  /// A user label with at least `minSize` of the threads becomes one group, placed where its
  /// newest thread was. A thread with several such labels joins the label with the most threads
  /// (ties: the earlier label in `userLabelIds`). A label left with fewer than `minSize` threads
  /// after that gives its threads back as single rows, and the choice is redone without it. A
  /// `kept` label (an open bundle) stays a group however few threads it has, and takes any thread
  /// carrying it first.
  public static func groupByLabel<Thread>(
    _ threads: [Thread], labelsOf: (Thread) -> [String], userLabelIds: [String],
    minSize: Int = minGroupSize, kept: Set<String> = []
  ) -> [ListEntry<Thread>] {
    // a label listed twice keeps its last index, as in TS's `Map`.
    var order: [String: Int] = [:]
    for (index, id) in userLabelIds.enumerated() {
      order[id] = index
    }
    var candidates = Set(userLabelIds)
    var assignment: [String?] = []
    while true {
      var counts: [String: Int] = [:]
      for thread in threads {
        for label in labelsOf(thread) where candidates.contains(label) {
          counts[label, default: 0] += 1
        }
      }
      let eligible = Set(
        counts.filter { label, count in count >= minSize || kept.contains(label) }.keys)
      assignment = []
      var sizes: [String: Int] = [:]
      for thread in threads {
        var best: String? = nil
        for label in labelsOf(thread) where eligible.contains(label) {
          if let current = best {
            if ranksAbove(label, current, kept: kept, counts: counts, order: order) {
              best = label
            }
          } else {
            best = label
          }
        }
        assignment.append(best)
        if let best { sizes[best, default: 0] += 1 }
      }
      let tooSmall = Set(
        sizes.filter { label, size in size < minSize && !kept.contains(label) }.keys)
      if tooSmall.isEmpty { break }
      candidates = eligible.subtracting(tooSmall)
    }

    var out: [ListEntry<Thread>] = []
    var groups: [String: [Thread]] = [:]
    var positions: [String: Int] = [:]
    for (thread, label) in zip(threads, assignment) {
      if let label {
        if groups[label] == nil {
          positions[label] = out.count
          out.append(.group(labelId: label, threads: []))
        }
        groups[label, default: []].append(thread)
      } else {
        out.append(.thread(thread))
      }
    }
    for (label, position) in positions {
      out[position] = .group(labelId: label, threads: groups[label] ?? [])
    }
    return out
  }

  private static func ranksAbove(
    _ label: String, _ other: String, kept: Set<String>, counts: [String: Int],
    order: [String: Int]
  ) -> Bool {
    if kept.contains(label) != kept.contains(other) {
      return kept.contains(label)
    } else if counts[label] != counts[other] {
      return (counts[label] ?? 0) > (counts[other] ?? 0)
    } else {
      return (order[label] ?? 0) < (order[other] ?? 0)
    }
  }
}
