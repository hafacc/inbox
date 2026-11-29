import Foundation

/// where a chip left the free text: the chip, its place among the chips, and the text before it.
public struct ChipSpot: Sendable, Hashable, Codable {
  /// the chip that formed.
  public let chip: SearchChip
  /// its index in the chips.
  public let index: Int
  /// free text before where the chip was.
  public let before: String

  /// make a spot.
  public init(chip: SearchChip, index: Int, before: String) {
    self.chip = chip
    self.index = index
    self.before = before
  }
}

/// the search field after its free text changes.
public struct TypedField: Sendable, Hashable {
  /// every chip, the ones just formed last.
  public let chips: [SearchChip]
  /// the free text parsed after the chips.
  public let parsed: ParsedQuery
  /// where the last chip formed, while it can still go back before an `OR`.
  public let spot: ChipSpot?
}

/// a chip that sees `OR` typed after it goes back into the text (`shared/src/chip-or.ts`), since
/// `from:alice OR world` only means what it says as text.
public enum ChipOr {
  /// spot of the one chip that `parseQuery(text, cursor, tags)` turned into `formed`, leaving
  /// `free`; `index` is where the chip lands among the chips.
  public static func chipSpot(
    _ text: String, cursor: Int, formed: [SearchChip], free: String, index: Int,
    tags: Bool = false
  ) -> ChipSpot? {
    guard formed.count == 1, let chip = formed.first else { return nil }
    let chipText = Search.formatChip(chip)
    let token = Search.tokenize(text).first { candidate in
      if cursor >= candidate.start && cursor <= candidate.end { return false }
      if let made = Search.tokenChip(candidate, tags: tags) {
        return Search.formatChip(made) == chipText
      } else {
        return false
      }
    }
    if let token {
      return ChipSpot(
        chip: chip, index: index,
        before: SearchText.slice(free, 0, min(token.start, SearchText.length(free))))
    } else {
      return nil
    }
  }

  /// free text with the chip put back where it was when the next word is a top-level `OR`, else
  /// nil.
  public static func unchipBeforeOr(_ spot: ChipSpot, text: String, cursor: Int) -> SearchEdit? {
    if !JavaScriptText.startsWith(text, spot.before) { return nil }
    let beforeLength = SearchText.length(spot.before)
    let rest = SearchText.slice(text, beforeLength)
    if Search.tokenize(rest).first?.text != "OR" {
      return nil
    } else {
      let lead = spot.before.utf16.last.map(SearchText.isSpace) ?? true ? "" : " "
      let trail = rest.utf16.first.map(SearchText.isSpace) == true ? "" : " "
      let inserted = "\(lead)\(Search.formatChip(spot.chip))\(trail)"
      return SearchEdit(
        text: "\(spot.before)\(inserted)\(rest)",
        cursor: cursor >= beforeLength ? cursor + SearchText.length(inserted) : cursor)
    }
  }

  /// the search field after the free text becomes `text`, with the cursor at `cursor` (nil when
  /// the field isn't focused): finished operators (and, with `tags`, `#tags`) become chips, and
  /// the last chip goes back into the text when `OR` is typed after it.
  public static func typeFree(
    _ chips: [SearchChip], spot: ChipSpot?, text: String, cursor: Int?, tags: Bool = false
  ) -> TypedField {
    var back: SearchEdit?
    if let spot, spot.index >= 0, spot.index == chips.count - 1, chips[spot.index] == spot.chip {
      back = unchipBeforeOr(spot, text: text, cursor: cursor ?? SearchText.length(text))
    }
    let kept = back == nil ? chips : Array(chips.dropLast())
    let typed = back?.text ?? text
    let at = back?.cursor ?? cursor
    let parsed = Search.parseQuery(typed, cursor: at, tags: tags)
    if parsed.chips.isEmpty {
      return TypedField(chips: kept, parsed: parsed, spot: back == nil ? spot : nil)
    } else {
      return TypedField(
        chips: kept + parsed.chips, parsed: parsed,
        spot: chipSpot(
          typed, cursor: at ?? SearchText.length(typed), formed: parsed.chips, free: parsed.free,
          index: kept.count, tags: tags))
    }
  }
}
