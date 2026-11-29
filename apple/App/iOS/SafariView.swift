import SafariServices
import SwiftUI

/// a web page in an in-app Safari view, as Android opens a sender's page in a browser tab.
struct SafariView: UIViewControllerRepresentable {
  /// the page.
  var url: URL

  func makeUIViewController(context: Context) -> SFSafariViewController {
    SFSafariViewController(url: url)
  }

  func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// a page to show in a Safari view.
struct WebPage: Identifiable {
  /// the page's address, which is also its key.
  var url: URL
  /// its key.
  var id: URL { url }
}
