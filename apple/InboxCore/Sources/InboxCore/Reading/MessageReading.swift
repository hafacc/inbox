import Foundation

/// a message body ready for the thread's web view.
public struct DisplayedBody: Sendable, Hashable {
  /// body HTML, a fragment for inside `<body>`: cleaned, and darkened when a palette was given.
  public let html: String
  /// whether the body came from the plain-text part (no HTML part).
  public let isPlainText: Bool
  /// whether the mail draws a background of its own; plain mail sits straight on the page.
  public let hasOwnBackground: Bool
  /// whether anything in it loads from the network.
  public let hasRemoteImages: Bool
  /// remote image URLs, absolute, in order of appearance, without repeats.
  public let remoteImageUrls: [String]
  /// contents of the mail's `color-scheme` meta tags.
  public let colorSchemes: [String]
}

/// the thread screen's way from a Gmail message to what its web view shows: the body picked out
/// of the MIME tree (``Mime/extractBody(_:)``), cleaned
/// (``EmailHtml/cleanMessageHtml(_:cidUrls:cidMissing:)``), turned for dark mode
/// (``DarkMail/darkenMessageHtml(_:palette:colorSchemes:plain:)``) and wrapped in a document
/// with its CSP and styles.
public enum MessageReading {
  /// a `data:` URL for an inline part, from its own data or data fetched by its attachment id
  /// (both base64url, as Gmail gives them); nil when neither is at hand.
  public static func inlineDataUrl(_ part: InlinePart, fetched: String? = nil) -> String? {
    if let data = fetched ?? part.data {
      return "data:\(part.mimeType);base64,\(Mime.bytesToBase64(Mime.decodeBase64Url(data)))"
    } else {
      return nil
    }
  }

  /// the `cid:` map for ``EmailHtml/cleanMessageHtml(_:cidUrls:cidMissing:)``: each inline part
  /// whose data is at hand (its own, or in `fetched` by part id) as a data URL, by content id.
  public static func cidUrls(_ body: MessageBody, fetched: [String: String] = [:]) -> [String:
    String]
  {
    var urls: [String: String] = [:]
    for part in body.inline {
      if let url = inlineDataUrl(part, fetched: fetched[part.partId]) { urls[part.contentId] = url }
    }
    return urls
  }

  /// the placeholder labels for inline parts that couldn't be fetched (offline), by content id.
  public static func cidMissing(_ parts: [InlinePart]) -> [String: String] {
    var labels: [String: String] = [:]
    for part in parts {
      labels[part.contentId] = EmailHtml.missingPartLabel(part.filename, size: part.size)
    }
    return labels
  }

  /// a message's body as the web view shows it.
  ///
  /// the HTML part cleaned, else the plain-text part as HTML, else nil. `html` and `text` stand in
  /// for the parts, for a body with its quoted earlier message folded away. With `showImages` and
  /// remote images in it, its images load from absolute URLs (``EmailHtml/absoluteImages(_:)``);
  /// with `viewWidth` (CSS pixels), fixed-width layouts are narrowed to it
  /// (``EmailHtml/fitWideLayouts(_:viewWidth:)``). With `darkPalette` (dark mode), mail is
  /// darkened, judged as plain when it has no background of its own.
  ///
  /// ```swift
  /// let body = Mime.extractBody(message.payload)
  /// if let shown = MessageReading.displayedBody(
  ///   body, cidUrls: MessageReading.cidUrls(body), darkPalette: Themes.darkPalette(theme))
  /// {
  ///   let colors = Themes.emailStyle(theme, mode: .dark)
  ///   webView.loadHTMLString(
  ///     MessageReading.document(shown, showImages: false, colors: colors), baseURL: nil)
  /// }
  /// ```
  public static func displayedBody(
    _ body: MessageBody, html: String? = nil, text: String? = nil,
    cidUrls: [String: String] = [:], cidMissing: [String: String] = [:],
    darkPalette: DarkPalette? = nil, showImages: Bool = false, viewWidth: Int = 0
  ) -> DisplayedBody? {
    if let source = html ?? body.html {
      let clean = EmailHtml.cleanMessageHtml(source, cidUrls: cidUrls, cidMissing: cidMissing)
      let loaded =
        showImages && clean.hasRemoteImages ? EmailHtml.absoluteImages(clean.html) : clean.html
      let fitted = EmailHtml.fitWideLayouts(loaded, viewWidth: viewWidth)
      let ownBackground = EmailHtml.hasOwnBackground(fitted)
      let shown =
        darkPalette.map { palette in
          DarkMail.darkenMessageHtml(
            fitted, palette: palette, colorSchemes: clean.colorSchemes, plain: !ownBackground)
        } ?? fitted
      return DisplayedBody(
        html: shown, isPlainText: false, hasOwnBackground: ownBackground,
        hasRemoteImages: clean.hasRemoteImages, remoteImageUrls: clean.remoteImageUrls,
        colorSchemes: clean.colorSchemes)
    } else if let text = text ?? body.text {
      return DisplayedBody(
        html: EmailHtml.plainTextHtml(text), isPlainText: true, hasOwnBackground: false,
        hasRemoteImages: false, remoteImageUrls: [], colorSchemes: [])
    } else {
      return nil
    }
  }

  /// the document a displayed body is shown in, as Android's message view builds it.
  ///
  /// CSP (remote images only once `showImages`), base styles, and the theme's mail colors
  /// (`colors`, from ``Themes/emailStyle(_:mode:)``). Plain mail has its backgrounds cleared and
  /// sits close to the page; with `codeBackground`, inline code the mail doesn't style itself is a
  /// monospace chip on that color.
  public static func document(
    _ body: DisplayedBody, showImages: Bool, colors: String, codeBackground: String? = nil
  ) -> String {
    let plain = !body.hasOwnBackground
    // blocked images keep their space but don't show a broken-image icon.
    let hideBlocked = showImages ? "" : "img[src^=\"http\"],img[src^=\"//\"]{visibility:hidden}"
    // plain mail has every background cleared, so its chips need theirs back.
    let code =
      codeBackground.map { background in
        ":not(pre)>code{font-family:monospace;font-size:13px;padding:1px 4px;border-radius:4px;"
          + "background:\(background)}"
          + "html[data-plain] :not(pre)>code{background-color:\(background)!important}"
      } ?? ""
    return "<!doctype html><html\(plain ? " data-plain" : "")><head><meta charset=\"utf-8\">"
      + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
      + "<meta http-equiv=\"Content-Security-Policy\" "
      + "content=\"\(EmailHtml.messageCsp(showImages: showImages))\">"
      + "<style>\(hideBlocked)"
      + "html,body{margin:0;padding:0;font:14px/22px -apple-system,sans-serif;"
      + "overflow-wrap:anywhere}"
      + "body{padding:12px 0}"
      + "img{max-width:100%;height:auto}table{max-width:100%}"
      + "blockquote{margin:0 0 0 8px;padding-left:8px;border-left:2px solid}"
      + colors
      + "html[data-plain],html[data-plain] *{background-color:transparent!important}"
      + "html[data-plain] body{padding:2px 0}"
      + code
      + "</style></head><body>\(body.html)</body></html>"
  }
}
