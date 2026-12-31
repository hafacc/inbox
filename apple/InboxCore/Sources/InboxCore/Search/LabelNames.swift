import Foundation

/// a label as naming reads it.
public struct NamedLabel: Sendable, Hashable, Codable {
  /// gmail label id.
  public let id: String
  /// full name, `/` between nested parts.
  public let name: String
  /// `user` for the user's own labels, `system` for Gmail's.
  public let type: String?

  /// make a label.
  public init(id: String, name: String, type: String? = nil) {
    self.id = id
    self.name = name
    self.type = type
  }
}

/// a label's new full name in a rename.
public struct LabelRename: Sendable, Hashable, Codable {
  /// gmail label id.
  public let id: String
  /// the new full name.
  public let name: String
}

/// user label names (`shared/src/label-names.ts`): nesting by `/`, list order, which names can be
/// used, and renames that carry nested labels along.
public enum LabelNames {
  /// the parent part of a nested name (`Home/Bills` → `Home`), or nil.
  public static func parentName(_ name: String) -> String? {
    let units = SearchText.units(name)
    let index = SearchText.lastIndexOf(units, SearchText.slash, from: units.count - 1)
    return index <= 0 ? nil : SearchText.slice(units, 0, index)
  }

  /// the last part of a nested name.
  public static func leafName(_ name: String) -> String {
    let units = SearchText.units(name)
    return SearchText.slice(
      units, SearchText.lastIndexOf(units, SearchText.slash, from: units.count - 1) + 1)
  }

  /// a label's full name from its parent and own name; a `/` typed in its own name becomes `-`.
  public static func nestedName(parent: String?, leaf: String) -> String {
    let own = JavaScriptText.trim(leaf).replacingOccurrences(of: "/", with: "-")
    if let parent, !parent.isEmpty {
      return "\(parent)/\(own)"
    } else {
      return own
    }
  }

  private static func folded(_ text: String) -> String {
    String(
      String.UnicodeScalarView(
        text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter { scalar in
          !JavaScriptText.isMark(scalar.value)
        }))
  }

  /// label names in list order (`-1`, `0`, `1`): part by part, ignoring case and accents, so each
  /// label comes right before the labels nested under it (`Work`, `Work/A`, `Work 2`).
  public static func compareLabelNames(_ left: String, _ right: String) -> Int {
    let slash = { (scalar: Unicode.Scalar) in scalar == "/" }
    let leftParts = SearchText.split(left, where: slash).map(folded)
    let rightParts = SearchText.split(right, where: slash).map(folded)
    for (leftPart, rightPart) in zip(leftParts, rightParts) {
      let order = JavaScriptText.compare(leftPart, rightPart)
      if order != 0 { return order }
    }
    let depth = leftParts.count - rightParts.count
    return depth != 0 ? depth.signum() : JavaScriptText.compare(left, right)
  }

  /// items sorted by their names' ``compareLabelNames(_:_:)`` order.
  public static func sortLabels<Label>(_ labels: [Label], name: (Label) -> String) -> [Label] {
    SearchText.stableSorted(labels) { left, right in
      compareLabelNames(name(left), name(right)) < 0
    }
  }

  /// the labels a rename touches: the label and every user label nested under it (its name and a
  /// `/`, in any case), with their new names.
  public static func renames(_ labels: [NamedLabel], id: String, newName: String) -> [LabelRename] {
    let name = JavaScriptText.trim(newName)
    guard let label = labels.first(where: { candidate in candidate.id == id }), !name.isEmpty,
      name != label.name
    else { return [] }
    let prefix = "\(label.name)/".lowercased()
    let oldLength = SearchText.length(label.name)
    return [LabelRename(id: id, name: name)]
      + labels.filter { candidate in
        candidate.type == "user" && JavaScriptText.startsWith(candidate.name.lowercased(), prefix)
      }
      .map { candidate in
        LabelRename(id: candidate.id, name: name + SearchText.slice(candidate.name, oldLength))
      }
  }

  /// why a full label name can't be used, or nil when it can; `exceptId` is the label being
  /// renamed.
  public static func labelNameError(
    _ labels: [NamedLabel], name: String, exceptId: String? = nil
  ) -> String? {
    let trimmed = JavaScriptText.trim(name)
    if trimmed.isEmpty || JavaScriptText.trim(leafName(trimmed)).isEmpty {
      return "A label needs a name"
    } else {
      let wanted = trimmed.lowercased()
      let taken = labels.first { label in
        label.id != exceptId && label.name.lowercased() == wanted
      }
      return taken.map { label in "There's already a label named \(label.name)" }
    }
  }

  /// the label Gmail counts as named `name`, ignoring case as Gmail does (so making `name` again
  /// is refused as a duplicate), or nil.
  public static func labelNamed(_ labels: [NamedLabel], name: String) -> NamedLabel? {
    let wanted = JavaScriptText.trim(name).lowercased()
    return labels.first { label in label.name.lowercased() == wanted }
  }
}
