import InboxCore
import SwiftUI
import WebKit

/// an email's page in a web view as tall as its content, so the thread scrolls as one page.
///
/// the page is InboxCore's `MessageReading.document`: cleaned HTML, its content policy and the
/// theme's mail colors; no scripts, links opening outside. Its height follows the page as images arrive. Mail
/// wider than the view opens scaled down to fit its width. Two fingers pinch it bigger, from the
/// size it opens at; zoomed, a drag pans it (one that starts sideways only sideways, and the swipe
/// between threads leaves it alone; `ThreadPageRecognizer`), and a double tap puts it back, as
/// Android's message view does. A long press on a link opens the system context menu with Open, Copy link and Share (`LinkActions`), with no
/// preview that would load the page; VoiceOver offers them as actions too.
struct HTMLBody: UIViewRepresentable {
  /// the whole page to show.
  var page: String
  /// the page's height, as measured once it loads and whenever its content grows.
  @Binding var height: CGFloat
  /// hears that a page first drew.
  var onLoaded: () -> Void = {}
  /// shows a notice, as when no app opens a link.
  var onNotice: @MainActor (String) -> Void = { _ in }

  // scales mail still wider than the view (after `fitWideLayouts`) down to fit its width with CSS
  // `zoom` on the body, as web's `fitScale` on a phone, so text stays sharp and pinch zoom starts
  // from the fitted size.
  private static let fitScript = """
    (() => {
      const body = document.body;
      if (!body) return;
      const root = document.documentElement;
      body.style.removeProperty("zoom");
      const width = root.clientWidth;
      if (width === 0 || body.scrollWidth <= width) return;
      // WebKit would enlarge the scaled-down text again, pushing lines past the edge.
      root.style.setProperty("-webkit-text-size-adjust", "100%");
      let zoom = width / body.scrollWidth;
      body.style.setProperty("zoom", String(zoom));
      // zoom lays the body out again (percentage widths grow), so check the result once.
      const zoomed = body.scrollWidth * zoom;
      if (zoomed > width) {
        zoom *= width / zoomed;
        body.style.setProperty("zoom", String(zoom));
      }
    })()
    """

  // the page's height in CSS pixels, which pinch zoom doesn't change: the body's own scroll height
  // scaled by `fitScript`'s zoom, as web's `measure`.
  private static let heightScript = """
    (() => {
      const body = document.body;
      const zoom = Number(body.style.zoom) || 1;
      const box = body.getBoundingClientRect();
      return Math.ceil(Math.max(box.bottom, box.top + body.scrollHeight * zoom));
    })()
    """

  // each link's address, which VoiceOver offers actions for.
  private static let linksScript = """
    [...document.querySelectorAll("a[href]")]
      .map((link) => link.href)
      .filter((href) => !/^(about|javascript|data):/i.test(href))
    """

  /// follows the page's height and sends tapped links to the system.
  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate,
    UIGestureRecognizerDelegate
  {
    /// the view it serves.
    var parent: HTMLBody
    /// the page last loaded.
    var loaded: String?
    private var sizeWatch: NSKeyValueObservation?

    /// a coordinator for `parent`.
    init(_ parent: HTMLBody) {
      self.parent = parent
    }

    /// fits and measures again whenever the content's height changes, as when images arrive, and
    /// whenever the view's width does, as when the phone turns.
    func watch(_ webView: WKWebView) {
      sizeWatch = webView.scrollView.observe(\.contentSize, options: [.old, .new]) {
        [weak self, weak webView] _, change in
        // WebKit sets the same size again on every frame for a while after a load.
        guard change.oldValue?.height != change.newValue?.height else { return }
        Task { @MainActor in
          guard let webView else { return }
          // a pinch changes the content's size too; the fit stays as it opened then.
          let scrollView = webView.scrollView
          if scrollView.isZooming || scrollView.zoomScale > scrollView.minimumZoomScale {
            self?.measure(webView)
          } else {
            self?.refit(webView)
          }
        }
      }
      (webView as? MailWebView)?.onWidthChange = { [weak self, weak webView] in
        guard let webView, self?.loaded != nil else { return }
        self?.refit(webView)
      }
    }

    /// fits a wide page to the view's width and measures it once it has loaded, and says it drew
    /// once it has its height, so it doesn't show at the height it held before.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      refit(webView) { [weak self] in self?.parent.onLoaded() }
    }

    /// fits the page to the view's width again, as web's `refit`: its content can grow wider after
    /// it opened (an image or font that loads late) and the view narrower or wider (a turn of the
    /// phone); then measures it and runs `then`.
    func refit(_ webView: WKWebView, then: @escaping @MainActor () -> Void = {}) {
      webView.evaluateJavaScript(HTMLBody.fitScript) { [weak self, weak webView] _, _ in
        Task { @MainActor in
          guard let webView else { return }
          self?.measure(webView, then: then)
        }
      }
    }

    /// reads the page's height into the binding, then runs `then`, and where its links now lie.
    func measure(_ webView: WKWebView, then: @escaping @MainActor () -> Void = {}) {
      readLinks(webView)
      webView.evaluateJavaScript(HTMLBody.heightScript) { [weak self] value, _ in
        let height = (value as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        Task { @MainActor in
          if height > 0, abs((self?.parent.height ?? 0) - height) > 1 {
            self?.parent.height = height
          }
          then()
        }
      }
    }

    // reads the page's links and gives VoiceOver their actions.
    private func readLinks(_ webView: WKWebView) {
      webView.evaluateJavaScript(HTMLBody.linksScript) { [weak webView] value, _ in
        let hrefs = value as? [String] ?? []
        Task { @MainActor in
          guard let webView else { return }
          var seen = Set<URL>()
          let urls = hrefs.compactMap(URL.init(string:)).filter { seen.insert($0).inserted }
          webView.accessibilityCustomActions = LinkActions.accessibilityActions(urls)
        }
      }
    }

    /// a held link's context menu: Open, Copy link and Share under its address, with the
    /// link itself as the preview rather than the page it leads to.
    func webView(
      _ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo
    ) async -> UIContextMenuConfiguration? {
      guard let url = elementInfo.linkURL,
        !["about", "javascript", "data"].contains(url.scheme?.lowercased() ?? "")
      else { return nil }
      let notice = parent.onNotice
      return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
        UIMenu(
          title: LinkActions.shownAddress(url),
          children: LinkActions.items(url, notice: notice).map { item in
            UIAction(title: item.label, image: UIImage(systemName: item.symbol)) { _ in
              item.run()
            }
          })
      }
    }

    /// puts a zoomed page back to the size it opened at, fitted to the width.
    @objc func unzoom(_ recognizer: UITapGestureRecognizer) {
      guard let scrollView = recognizer.view as? UIScrollView,
        scrollView.zoomScale > scrollView.minimumZoomScale * 1.01
      else { return }
      scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
    }

    /// lets the page see the double tap too, so its links and selection keep working.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { true }

    /// loads only the page itself and sends every other navigation of the page (a link, a form,
    /// a refresh) outside, as Android's message view; a frame's own loads stay blocked.
    func webView(
      _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
      let url = navigationAction.request.url
      // `loadHTMLString` with no base URL loads the page as about:blank.
      if navigationAction.navigationType == .other, url?.scheme == "about",
        navigationAction.targetFrame?.isMainFrame != false
      {
        decisionHandler(.allow)
      } else {
        decisionHandler(.cancel)
        if let url, navigationAction.targetFrame?.isMainFrame != false {
          let notice = parent.onNotice
          Task {
            if await !UIApplication.shared.open(url) { notice("No app opens this link") }
          }
        }
      }
    }
  }

  // the page loaded once at launch; kept so WebKit stays started.
  private static var warmPage: WKWebView?

  /// starts WebKit with an empty page soon after launch, so the first email opened doesn't stall
  /// its screen's push (and its top bar's buttons) while WebKit starts.
  static func warmUp() {
    guard warmPage == nil else { return }
    let webView = WKWebView(frame: .zero, configuration: configuration())
    webView.loadHTMLString("", baseURL: nil)
    warmPage = webView
  }

  private static func configuration() -> WKWebViewConfiguration {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    configuration.dataDetectorTypes = []
    return configuration
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> WKWebView {
    let webView = MailWebView(frame: .zero, configuration: Self.configuration())
    webView.navigationDelegate = context.coordinator
    webView.uiDelegate = context.coordinator
    webView.isOpaque = false
    webView.backgroundColor = .clear
    webView.scrollView.backgroundColor = .clear
    // the page is as tall as its content, so it only pans when zoomed or wider than the view.
    webView.scrollView.bounces = false
    webView.scrollView.showsVerticalScrollIndicator = false
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    // a drag along one axis stays on it, so a sideways pan doesn't drift the zoomed page up or down.
    webView.scrollView.isDirectionalLockEnabled = true
    let unzoom = UITapGestureRecognizer(
      target: context.coordinator, action: #selector(Coordinator.unzoom))
    unzoom.numberOfTapsRequired = 2
    unzoom.delegate = context.coordinator
    webView.scrollView.addGestureRecognizer(unzoom)
    context.coordinator.watch(webView)
    return webView
  }

  func updateUIView(_ webView: WKWebView, context: Context) {
    context.coordinator.parent = self
    if context.coordinator.loaded != page {
      context.coordinator.loaded = page
      webView.loadHTMLString(page, baseURL: nil)
    }
  }
}

/// an email's web view, which says when its width changes once laid out, as when the phone turns.
final class MailWebView: WKWebView {
  /// hears that the view's width changed after its first layout.
  var onWidthChange: @MainActor () -> Void = {}
  private var laidOutWidth: CGFloat = 0

  override func layoutSubviews() {
    super.layoutSubviews()
    let width = bounds.width
    guard width > 0, width != laidOutWidth else { return }
    let changed = laidOutWidth > 0
    laidOutWidth = width
    if changed { onWidthChange() }
  }
}
