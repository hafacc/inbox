import Foundation

/// a `mailto:` unsubscribe: send this message.
public struct UnsubscribeMail: Sendable, Hashable, Codable {
  /// recipient.
  public let address: String
  /// subject, empty when none is given.
  public let subject: String
  /// body, empty when none is given.
  public let body: String
}

/// which way of unsubscribing to use.
public enum UnsubscribeChoice: String, Sendable, Hashable, Codable {
  /// POST to the one-click URL.
  case oneClick
  /// send the mail.
  case mailto
  /// open the URL in a browser.
  case url
}

/// the ways a message offers to unsubscribe, and which to use.
public struct UnsubscribeOptions: Sendable, Hashable, Codable {
  /// https URL to POST ``Unsubscribe/oneClickBody`` to (RFC 8058), or nil.
  public let oneClickUrl: String?
  /// mail to send, or nil.
  public let mailto: UnsubscribeMail?
  /// Http(s) URL to open in a browser, or nil.
  public let url: String?
  /// the one to use: one-click, then mailto, then the URL; nil when there is none.
  public let preferred: UnsubscribeChoice?
}

/// list-Unsubscribe (RFC 2369) and List-Unsubscribe-Post (RFC 8058) read into the ways to
/// unsubscribe (`shared/src/unsubscribe.ts`).
public enum Unsubscribe {
  /// body of the one-click POST, sent as `application/x-www-form-urlencoded`.
  public static let oneClickBody = "List-Unsubscribe=One-Click"

  /// percent-decode as UTF-8; a sequence that isn't valid is kept as written.
  private static func decoded(_ text: String) -> String {
    if let whole = PercentDecoding.strict(text) {
      return whole
    } else {
      return text.replacing(/(%[0-9A-Fa-f]{2})+/) { run in
        PercentDecoding.strict(String(run.0)) ?? String(run.0)
      }
    }
  }

  private static func withoutWhitespace(_ text: some StringProtocol) -> String {
    String(
      String.UnicodeScalarView(
        text.unicodeScalars.filter { scalar in
          !JavaScriptText.isWhitespace(scalar)
        }))
  }

  /// the URIs a `List-Unsubscribe` header lists, in order: `<…>` entries, else bare ones.
  public static func listUnsubscribeUris(_ header: String) -> [String] {
    let unfolded = header.replacing(/\r?\n[ \t]*/, with: " ")
    let bracketed = unfolded.matches(of: /<([^>]*)>/).map { match in withoutWhitespace(match.1) }
    let uris =
      bracketed.isEmpty
      ? unfolded.replacing(/\([^)]*\)/, with: " ")
        .split(separator: ",", omittingEmptySubsequences: false)
        .map { part in JavaScriptText.trim(String(part)) }
      : bracketed
    return uris.filter { uri in
      uri.wholeMatch(of: /(?i)(https?|mailto):.+/) != nil
        && !uri.unicodeScalars.contains(where: JavaScriptText.isWhitespace)
    }
  }

  /// addresses in a decoded `mailto:` address list, trimmed, empty ones left out.
  private static func addressList(_ text: String) -> [String] {
    text.split(separator: ",", omittingEmptySubsequences: false)
      .map { part in JavaScriptText.trim(String(part)) }
      .filter { part in !part.isEmpty }
  }

  /// a `mailto:` URI (RFC 6068) as a message to send, or nil.
  ///
  /// Only the first address is used (from before `?`, else from `to=`), and only when it is one
  /// plain address, so an encoded `,` or line break can't add recipients or headers.
  public static func parseMailto(_ uri: String) -> UnsubscribeMail? {
    let trimmed = JavaScriptText.trim(uri)
    guard let match = trimmed.wholeMatch(of: /(?is)mailto:([^?]*)(?:\?(.*))?/) else {
      return nil
    }
    var addresses = addressList(decoded(String(match.1)))
    var subject = ""
    var body = ""
    for pair in (match.2 ?? "").split(separator: "&", omittingEmptySubsequences: false) {
      guard let equals = pair.firstIndex(of: "=") else { continue }
      let name = pair[..<equals].lowercased()
      let value = decoded(String(pair[pair.index(after: equals)...]))
      if name == "subject" {
        subject = value
      } else if name == "body" {
        body = value
      } else if name == "to" {
        addresses += addressList(value)
      }
    }
    if let address = addresses.first, PlainAddress.isPlainAddress(address) {
      return UnsubscribeMail(address: address, subject: subject, body: body)
    } else {
      return nil
    }
  }

  /// whether `List-Unsubscribe-Post` asks for one-click unsubscribe.
  public static func isOneClick(_ post: String?) -> Bool {
    if let post {
      return withoutWhitespace(post).lowercased() == oneClickBody.lowercased()
    } else {
      return false
    }
  }

  /// read `List-Unsubscribe` and `List-Unsubscribe-Post` (either may be nil).
  ///
  /// One-click needs the POST header to be exactly `List-Unsubscribe=One-Click` (case and spaces
  /// aside) and an https URI; it is the first https URI listed. `url` is the first http(s) URI and
  /// `mailto` the first `mailto:` with an address. `preferred` picks one-click, then mailto, then
  /// the URL.
  public static func parseUnsubscribe(_ listUnsubscribe: String?, _ listUnsubscribePost: String?)
    -> UnsubscribeOptions
  {
    let uris = listUnsubscribe.map(listUnsubscribeUris) ?? []
    let url = uris.first { uri in uri.prefixMatch(of: /(?i)https?:/) != nil }
    let https = uris.first { uri in uri.prefixMatch(of: /(?i)https:/) != nil }
    let oneClickUrl = isOneClick(listUnsubscribePost) ? https : nil
    let mailto = uris.lazy
      .filter { uri in uri.prefixMatch(of: /(?i)mailto:/) != nil }
      .compactMap(parseMailto)
      .first
    let preferred: UnsubscribeChoice? =
      if oneClickUrl != nil {
        .oneClick
      } else if mailto != nil {
        .mailto
      } else if url != nil {
        .url
      } else {
        nil
      }
    return UnsubscribeOptions(
      oneClickUrl: oneClickUrl, mailto: mailto, url: url, preferred: preferred)
  }
}
