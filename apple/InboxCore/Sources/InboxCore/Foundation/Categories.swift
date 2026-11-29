import Foundation

/// labels a `threads.modify` adds and removes.
public struct LabelDelta: Sendable, Hashable, Codable {
  /// label ids added.
  public let add: [String]
  /// label ids removed.
  public let remove: [String]

  /// make a change from the labels added and removed.
  public init(add: [String], remove: [String]) {
    self.add = add
    self.remove = remove
  }
}

/// moving a thread between Gmail's categories from the label menu's Category choice
/// (`shared/src/categories.ts`).
public enum Categories {
  /// gmail's Primary category.
  public static let primaryCategory = GeneratedLabelIcons.data.primary.id

  /// gmail's categories in the order the label menu offers them, Primary first.
  public static let categoryIds = [
    primaryCategory, "CATEGORY_PROMOTIONS", "CATEGORY_SOCIAL", "CATEGORY_UPDATES",
    "CATEGORY_FORUMS",
  ]

  /// each category's fixed icon id, Primary included.
  public static let categoryChoiceIcons: [String: String] = GeneratedLabelIcons.data.categories
    .merging([primaryCategory: GeneratedLabelIcons.data.primary.icon]) { _, primary in primary }

  /// each category's fixed color tone, Primary included.
  public static let categoryChoiceTones: [String: LabelTone] = LabelPrefsRules.categoryTones
    .merging(
      [primaryCategory: LabelTone(rawValue: GeneratedLabelIcons.data.primary.tone) ?? .gray]
    ) { _, primary in primary }

  /// the category a thread is in, from the labels of all its messages: the first category other
  /// than Primary that it carries, in ``categoryIds`` order; Primary when it carries none.
  public static func threadCategory(_ labelIds: [String]) -> String {
    categoryIds.first { id in id != primaryCategory && labelIds.contains(id) } ?? primaryCategory
  }

  /// the label change that moves a thread into `chosen`.
  ///
  /// add it and remove every other category the thread carries. Nothing when the thread is already
  /// only in `chosen`.
  public static func categoryChange(_ labelIds: [String], chosen: String) -> LabelDelta {
    let remove = categoryIds.filter { id in id != chosen && labelIds.contains(id) }
    if remove.isEmpty && threadCategory(labelIds) == chosen {
      return LabelDelta(add: [], remove: [])
    } else {
      return LabelDelta(add: [chosen], remove: remove)
    }
  }

  /// a newest-first id list with `id` placed by date, so a thread moved out of a bundle stays
  /// listed until the lists are fetched again.
  ///
  /// Unchanged when `id` is already there; ids without a date are passed over; `id` goes last when
  /// nothing listed is older.
  public static func keepListed(_ ids: [String], id: String, dateOf: (String) -> Int64?)
    -> [String]
  {
    guard !ids.contains(id) else { return ids }
    let date = dateOf(id) ?? 0
    var listed = ids
    if let index = ids.firstIndex(where: { other in
      if let otherDate = dateOf(other) {
        return otherDate < date
      } else {
        return false
      }
    }) {
      listed.insert(id, at: index)
    } else {
      listed.append(id)
    }
    return listed
  }
}
