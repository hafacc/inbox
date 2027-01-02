import Foundation

/// a JavaScript regular expression of the compose rules, run by ICU (`NSRegularExpression`) over
/// UTF-16, so offsets match JavaScript's.
///
/// Patterns spell out JavaScript's `\s`, `\w` and `\b` (`ComposePattern.space`, `.word`,
/// `.boundary`) and write the end of input as `\z`, since ICU's own `\s`, `\w`, `\b` and `$`
/// differ.
struct ComposePattern: @unchecked Sendable {
  /// JavaScript's `\s`, as the inside of a character class.
  static let space =
    #"\t\n\x{0B}\f\r \x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}"#
    + #"\x{3000}\x{FEFF}"#
  /// JavaScript's `\w`, as the inside of a character class.
  static let word = "A-Za-z0-9_"
  /// JavaScript's `\b`.
  static let boundary = "(?:(?<=[\(word)])(?![\(word)])|(?<![\(word)])(?=[\(word)]))"

  private let regex: NSRegularExpression

  /// compile `pattern`, ignoring case with `ignoreCase`.
  init(_ pattern: String, ignoreCase: Bool = false) {
    do {
      regex = try NSRegularExpression(
        pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
    } catch {
      preconditionFailure("invalid pattern \(pattern): \(error)")
    }
  }

  /// every match in `text` from UTF-16 offset `start` on, as a global JavaScript regex finds them.
  func matches(_ text: String, from start: Int = 0) -> [ComposeMatch] {
    let string = text as NSString
    if start <= string.length {
      return regex.matches(
        in: text, options: [.withTransparentBounds, .withoutAnchoringBounds],
        range: NSRange(location: start, length: string.length - start)
      ).map { result in ComposeMatch(result: result, string: string) }
    } else {
      return []
    }
  }

  /// hand each match in `string` from UTF-16 offset `start` on to `body`, in order, until it
  /// returns false.
  func forEachMatch(
    _ string: NSString, from start: Int, _ body: (ComposeMatch) -> Bool
  ) {
    guard start <= string.length else { return }
    regex.enumerateMatches(
      in: string as String, options: [.withTransparentBounds, .withoutAnchoringBounds],
      range: NSRange(location: start, length: string.length - start)
    ) { result, _, stop in
      if let result, !body(ComposeMatch(result: result, string: string)) { stop.pointee = true }
    }
  }

  /// the first match in `text`, or nil.
  func firstMatch(_ text: String) -> ComposeMatch? {
    let string = text as NSString
    return regex.firstMatch(in: text, range: NSRange(location: 0, length: string.length)).map {
      result in ComposeMatch(result: result, string: string)
    }
  }

  /// the first match in `string` from UTF-16 offset `start` on, or nil.
  func firstMatch(in string: NSString, from start: Int) -> ComposeMatch? {
    if start <= string.length {
      return regex.firstMatch(
        in: string as String, options: [.withTransparentBounds, .withoutAnchoringBounds],
        range: NSRange(location: start, length: string.length - start)
      ).map { result in ComposeMatch(result: result, string: string) }
    } else {
      return nil
    }
  }

  /// the match starting exactly at UTF-16 offset `start` of `string`, as a sticky JavaScript
  /// regex finds it, or nil.
  func match(at start: Int, in string: NSString) -> ComposeMatch? {
    if start <= string.length {
      return regex.firstMatch(
        in: string as String,
        options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds],
        range: NSRange(location: start, length: string.length - start)
      ).map { result in ComposeMatch(result: result, string: string) }
    } else {
      return nil
    }
  }

  /// whether `text` holds a match.
  func test(_ text: String) -> Bool {
    firstMatch(text) != nil
  }

  /// `text` with each match replaced by what `replacement` gives for it.
  func replacing(_ text: String, with replacement: (ComposeMatch) -> String) -> String {
    let string = text as NSString
    var out = ""
    var at = 0
    for match in matches(text) {
      out += string.substring(with: NSRange(location: at, length: match.start - at))
      out += replacement(match)
      at = match.end
    }
    return out + string.substring(from: at)
  }

  /// `text` with each match replaced by `replacement`, taken literally.
  func replacing(_ text: String, with replacement: String) -> String {
    replacing(text) { _ in replacement }
  }
}

/// one match of a ``ComposePattern``, with UTF-16 offsets.
struct ComposeMatch {
  fileprivate let result: NSTextCheckingResult
  fileprivate let string: NSString

  /// where the match starts.
  var start: Int { result.range.location }
  /// where the match ends (exclusive).
  var end: Int { result.range.location + result.range.length }
  /// the whole match.
  var text: String { string.substring(with: result.range) }

  /// capture group `index`, or nil when it took no part.
  func group(_ index: Int) -> String? {
    if index < result.numberOfRanges {
      let range = result.range(at: index)
      return range.location == NSNotFound ? nil : string.substring(with: range)
    } else {
      return nil
    }
  }
}
