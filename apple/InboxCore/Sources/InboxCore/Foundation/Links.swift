import Foundation

/// click-tracking redirect wrappers unwrapped to the link they lead to, where that link is in the
/// wrapper's own URL (`shared/src/links.ts`).
public enum Links {
  /// most wrappers unwrapped from one link (wrappers can be nested).
  public static let maxUnwrapDepth = 5

  /// the link a click-tracking wrapper leads to.
  ///
  /// Google (`google.com/url?q=`), Outlook Safe Links, Proofpoint URL Defense v2 and v3, Facebook,
  /// YouTube, Slack and LinkedIn redirects, nested up to ``maxUnwrapDepth``. Wrappers that only
  /// hold an id (Mailchimp, SendGrid, …) can't be unwrapped and are returned as they are, as is
  /// anything whose target isn't an http(s) or `mailto:` URL.
  public static func unwrapLink(_ link: String) -> String {
    var current = JavaScriptText.trim(link)
    for _ in 0..<maxUnwrapDepth {
      guard let url = ParsedUrl(current), url.scheme == "http" || url.scheme == "https",
        let target = wrappedTarget(url, current).map(JavaScriptText.trim),
        let next = ParsedUrl(target), ["http", "https", "mailto"].contains(next.scheme)
      else { break }
      current = target
    }
    return current
  }

  private static func wrappedTarget(_ url: ParsedUrl, _ text: String) -> String? {
    let host = url.host
    if host.wholeMatch(of: /(www\.)?google\.com/) != nil && url.path == "/url" {
      return url.firstParam("q", "url")
    } else if host.hasSuffix(".safelinks.protection.outlook.com") {
      return url.firstParam("url")
    } else if host == "urldefense.proofpoint.com" && url.path == "/v2/url" {
      return proofpointV2(url)
    } else if host == "urldefense.com" && url.path.hasPrefix("/v3/__") {
      return proofpointV3(text)
    } else if host.wholeMatch(of: /(l|lm)\.facebook\.com/) != nil && url.path == "/l.php" {
      return url.firstParam("u")
    } else if host.wholeMatch(of: /(www\.|m\.)?youtube\.com/) != nil && url.path == "/redirect" {
      return url.firstParam("q")
    } else if host == "slack-redir.net" && url.path == "/link" {
      return url.firstParam("url")
    } else if host.wholeMatch(of: /(www\.)?linkedin\.com/) != nil
      && url.path == "/redir/redirect"
    {
      return url.firstParam("url")
    } else {
      return nil
    }
  }

  // proofpoint URL Defense v2: `u=` with `-` for `%` and `_` for `/`.
  private static func proofpointV2(_ url: ParsedUrl) -> String? {
    if let value = url.param("u"), !value.isEmpty {
      return PercentDecoding.strict(
        value.replacingOccurrences(of: "-", with: "%").replacingOccurrences(of: "_", with: "/"))
    } else {
      return nil
    }
  }

  // proofpoint URL Defense v3: `/v3/__<url>__;…`; `*` marks characters kept elsewhere.
  private static func proofpointV3(_ text: String) -> String? {
    let pattern = /^https:\/\/urldefense\.com\/v3\/__([^\n\r\u{2028}\u{2029}]+?)__;/
      .ignoresCase().matchingSemantics(.unicodeScalar)
    if let match = text.firstMatch(of: pattern) {
      let target = String(match.1)
      return target.contains("*") ? nil : target
    } else {
      return nil
    }
  }
}

/// just enough of WHATWG URL parsing for the wrappers: scheme, lower-cased host, path and query.
private struct ParsedUrl {
  let scheme: String
  let host: String
  let path: String
  let query: String

  init?(_ text: String) {
    let schemePattern = /^([A-Za-z][A-Za-z0-9+.\-]*):(.*)$/
      .dotMatchesNewlines().matchingSemantics(.unicodeScalar)
    guard let match = text.firstMatch(of: schemePattern) else { return nil }
    let scheme = String(match.1).lowercased()
    let rest = String(match.2)
    guard scheme == "http" || scheme == "https" else {
      self.scheme = scheme
      host = ""
      path = rest
      query = ""
      return
    }
    let authorityPattern = /^[\/\\]{2}([^\/\\?#]*)([^?#]*)(?:\?([^#]*))?(?:#.*)?$/
      .dotMatchesNewlines().matchingSemantics(.unicodeScalar)
    guard let parts = rest.firstMatch(of: authorityPattern) else { return nil }
    var authority = String(parts.1)
    if let atSign = authority.lastIndex(of: "@") {
      authority = String(authority[authority.index(after: atSign)...])
    }
    let host = authority.replacing(/:\d*$/.matchingSemantics(.unicodeScalar), with: "")
      .lowercased()
    guard !host.isEmpty, !host.unicodeScalars.contains(where: JavaScriptText.isWhitespace)
    else { return nil }
    self.scheme = scheme
    self.host = host
    path = parts.2.isEmpty ? "/" : String(parts.2)
    query = parts.3.map(String.init) ?? ""
  }

  func param(_ name: String) -> String? {
    for pair in query.components(separatedBy: "&") {
      let key: String
      let value: String
      if let equals = pair.firstIndex(of: "=") {
        key = String(pair[..<equals])
        value = String(pair[pair.index(after: equals)...])
      } else {
        key = pair
        value = ""
      }
      if PercentDecoding.form(key) == name { return PercentDecoding.form(value) }
    }
    return nil
  }

  func firstParam(_ names: String...) -> String? {
    for name in names {
      if let value = param(name), !value.isEmpty { return value }
    }
    return nil
  }
}

/// percent-decoding as URLs and JavaScript's `decodeURIComponent` do it.
enum PercentDecoding {
  /// form-decode a query part: `+` is a space, then percent-decoding with replacement characters.
  static func form(_ text: String) -> String {
    decoded(text.replacingOccurrences(of: "+", with: " "), lossy: true) ?? text
  }

  /// percent-decode as UTF-8, a run that isn't valid UTF-8 with replacement characters; a `%`
  /// without two hex digits stays.
  static func lossy(_ text: String) -> String {
    decoded(text, lossy: true) ?? text
  }

  /// percent-decode as UTF-8 like `decodeURIComponent`, or nil where that throws.
  static func strict(_ text: String) -> String? {
    decoded(text, lossy: false)
  }

  private static func decoded(_ text: String, lossy: Bool) -> String? {
    let bytes = Array(text.utf8)
    var out: [UInt8] = []
    var index = 0
    while index < bytes.count {
      let run = escapeRun(bytes, from: index)
      if !run.decoded.isEmpty {
        if String(validating: run.decoded, as: UTF8.self) != nil {
          out += run.decoded
        } else if lossy {
          out += Array(String(decoding: run.decoded, as: UTF8.self).utf8)
        } else {
          return nil
        }
        index = run.end
      } else if bytes[index] == UInt8(ascii: "%") && !lossy {
        return nil
      } else {
        out.append(bytes[index])
        index += 1
      }
    }
    return String(decoding: out, as: UTF8.self)
  }

  private static func escapeRun(_ bytes: [UInt8], from start: Int) -> (decoded: [UInt8], end: Int) {
    var decoded: [UInt8] = []
    var index = start
    while index + 2 < bytes.count, bytes[index] == UInt8(ascii: "%"),
      let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2])
    {
      decoded.append(high << 4 | low)
      index += 3
    }
    return (decoded, index)
  }

  private static func hexValue(_ byte: UInt8) -> UInt8? {
    switch byte {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
    default: nil
    }
  }
}
