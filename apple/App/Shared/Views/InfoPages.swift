import SwiftUI

/// the project's issue tracker, where feedback goes.
let feedbackURL = URL(string: "https://github.com/hafacc/inbox/issues")!
/// the project's source code.
let sourceURL = URL(string: "https://github.com/hafacc/inbox")!
/// the web app's address, which a page's site links are relative to.
let siteURL = "https://inbox.hafa.cc"

/// a page bundled with the app (privacy or support), and where its web copy lives.
enum InfoPage: String, Identifiable {
  case privacy
  case support

  var id: String { rawValue }

  /// its web copy.
  var url: URL { URL(string: "\(siteURL)/\(rawValue)")! }

  /// its text, the repo's `docs/<page>.md` bundled as is.
  var markdown: String {
    if let url = Bundle.main.url(forResource: rawValue, withExtension: "md"),
      let text = try? String(contentsOf: url, encoding: .utf8)
    {
      return text
    } else {
      return "# \(rawValue.capitalized)\n\nThis page didn't load."
    }
  }

  /// the bundled page `url` names: the site's own `/privacy` or `/support`, as a full address or
  /// a site path, a trailing slash or not, as Android's `infoPageAt`.
  static func at(_ url: String) -> InfoPage? {
    var address = InfoText.url(url)
    while address.hasSuffix("/") { address.removeLast() }
    return [InfoPage.privacy, .support].first { $0.url.absoluteString == address }
  }
}

/// a run of a page's text: bold or not, and linked when `href` is set (a full address).
struct InfoSpan: Hashable {
  /// its text.
  var text: String
  /// whether it is bold.
  var bold = false
  /// where it links, or nil.
  var href: String?
}

/// one block of a bundled page: a heading, a paragraph or a bullet list.
enum InfoBlock: Hashable {
  /// a heading; level 1 is the page's title, 2 a section's.
  case heading(level: Int, spans: [InfoSpan])
  /// a paragraph.
  case paragraph([InfoSpan])
  /// a bulleted list, each item's runs.
  case bullets([[InfoSpan]])

  /// the blocks of `markdown`, as much of Markdown as the pages use, as Android's
  /// `parseInfoPage`: `#` headings, paragraphs (lines joined), `-` lists whose items run on over
  /// the lines after them, `**bold**`, `[text](href)` links and bare web and email addresses,
  /// which link as on the web.
  static func parse(_ markdown: String) -> [InfoBlock] {
    var blocks: [InfoBlock] = []
    var paragraph: [String] = []
    var items: [[String]] = []
    func flush() {
      if !paragraph.isEmpty {
        blocks.append(.paragraph(InfoText.spans(paragraph.joined(separator: " "))))
      }
      if !items.isEmpty {
        blocks.append(.bullets(items.map { InfoText.spans($0.joined(separator: " ")) }))
      }
      paragraph = []
      items = []
    }
    for raw in markdown.components(separatedBy: "\n") {
      let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      let heading = line.wholeMatch(of: /(#{1,6})\s+(.*)/)
      // an indented line runs on the item above it.
      let bullet =
        raw.first.map { !$0.isWhitespace } == true ? line.wholeMatch(of: /[-*]\s+(.*)/) : nil
      if line.isEmpty {
        flush()
      } else if let heading {
        flush()
        blocks.append(.heading(level: heading.1.count, spans: InfoText.spans(String(heading.2))))
      } else if let bullet {
        if !paragraph.isEmpty { flush() }
        items.append([String(bullet.1)])
      } else if !items.isEmpty {
        items[items.count - 1].append(line)
      } else {
        paragraph.append(line)
      }
    }
    flush()
    return blocks
  }

  /// the page's title: its first level-1 heading, as plain text.
  static func title(_ blocks: [InfoBlock]) -> String? {
    for block in blocks {
      if case .heading(1, let spans) = block { return spans.map(\.text).joined() }
    }
    return nil
  }
}

/// a page's inline text, as Android's `infoSpans` and `infoUrl`.
enum InfoText {
  // bold, a `[text](href)` link, and the bare web and email addresses GitHub-flavored Markdown
  // links.
  nonisolated(unsafe) private static let inline =
    /\*\*(.+?)\*\*|\[([^\]]+)\]\(([^)\s]+)\)|(https?:\/\/[^\s<]*[^\s<.,:;"')\]])|([A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)/

  /// the runs of `text`: bold, links (a site path made a full address on the site) and plain text.
  static func spans(_ text: String, bold: Bool = false) -> [InfoSpan] {
    var spans: [InfoSpan] = []
    var end = text.startIndex
    for match in text.matches(of: inline) {
      if match.range.lowerBound > end {
        spans.append(InfoSpan(text: String(text[end..<match.range.lowerBound]), bold: bold))
      }
      if let strong = match.1 {
        spans += self.spans(String(strong), bold: true)
      } else if let words = match.2, let href = match.3 {
        spans.append(InfoSpan(text: String(words), bold: bold, href: url(String(href))))
      } else if let web = match.4 {
        spans.append(InfoSpan(text: String(web), bold: bold, href: String(web)))
      } else if let email = match.5 {
        spans.append(InfoSpan(text: String(email), bold: bold, href: "mailto:\(email)"))
      }
      end = match.range.upperBound
    }
    if end < text.endIndex { spans.append(InfoSpan(text: String(text[end...]), bold: bold)) }
    return spans
  }

  /// `href` as a full address: a site path on the site, any address with a scheme as it is.
  static func url(_ href: String) -> String {
    href.firstMatch(of: /^[a-zA-Z][a-zA-Z0-9+.-]*:/) != nil ? href : siteURL + href
  }
}

/// a bundled page in a sheet, so reading it doesn't leave the app, its title in the navigation bar
/// with Close and a button that opens its web copy; a link to the other bundled page switches the
/// sheet to it.
struct InfoSheet: View {
  @State var page: InfoPage
  @State private var web: URL?
  @Environment(\.paper) private var paper
  @Environment(\.dismiss) private var dismiss

  private func styled(_ spans: [InfoSpan]) -> AttributedString {
    var attributed = AttributedString()
    for span in spans {
      var run = AttributedString(span.text)
      if span.bold { run.font = Font.subheadline.weight(.semibold) }
      if let href = span.href, let url = URL(string: href) {
        run.link = url
        run.foregroundColor = paper.accent
      }
      attributed += run
    }
    return attributed
  }

  var body: some View {
    let blocks = InfoBlock.parse(page.markdown)
    let title = InfoBlock.title(blocks)
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
            switch block {
            case .heading(let level, let text):
              if level > 1 {
                Text(styled(text)).font(.headline).foregroundStyle(paper.text)
                  .padding(.top, 8)
              }
            case .paragraph(let text):
              Text(styled(text)).font(.subheadline).foregroundStyle(paper.textSecondary)
            case .bullets(let items):
              VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                  HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("•")
                    Text(styled(item))
                  }
                  .font(.subheadline)
                  .foregroundStyle(paper.textSecondary)
                }
              }
            }
          }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      // a new page starts at its top.
      .id(page)
      .background(paper.card)
      .environment(
        \.openURL,
        OpenURLAction { url in
          if let bundled = InfoPage.at(url.absoluteString) {
            page = bundled
            return .handled
          } else if url.scheme == "http" || url.scheme == "https" {
            web = url
            return .handled
          } else {
            return .systemAction
          }
        }
      )
      .navigationTitle(title ?? "")
      .toolbarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(role: .close) { dismiss() }
        }
        ToolbarItem(placement: .primaryAction) {
          Button {
            web = page.url
          } label: {
            Image(systemName: "arrow.up.right.square")
          }
          .accessibilityLabel("Open on the web")
        }
      }
    }
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
    .webPage($web)
  }
}

/// one of the project's pages: Privacy and Support are in the app, the others on the web.
struct ProjectLink: Identifiable {
  /// what it says.
  var label: String
  /// the app's own copy, when it has one.
  var page: InfoPage?
  /// where it is on the web.
  var url: URL
  /// its key.
  var id: String { label }

  /// privacy, Support, Feedback and Source code, in that order.
  static let all = [
    ProjectLink(label: "Privacy", page: .privacy, url: InfoPage.privacy.url),
    ProjectLink(label: "Support", page: .support, url: InfoPage.support.url),
    ProjectLink(label: "Feedback", url: feedbackURL),
    ProjectLink(label: "Source code", url: sourceURL),
  ]
}

/// quiet Privacy, Support, Feedback and Source code links; Privacy and Support open the app's own
/// copy in a sheet, the others the web.
struct ProjectLinks: View {
  @State private var reading: InfoPage?
  @State private var web: URL?
  @Environment(\.paper) private var paper

  var body: some View {
    FlowingLinks {
      ForEach(ProjectLink.all) { link in
        Button {
          if let page = link.page { reading = page } else { web = link.url }
        } label: {
          Text(link.label).font(.footnote)
            .foregroundStyle(paper.textSecondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
      }
    }
    .sheet(item: $reading) { page in InfoSheet(page: page) }
    .webPage($web)
  }
}

extension View {
  /// shows the page at `url` while it is set: in a Safari view in the app on iOS, as Android
  /// opens one in a browser tab, and in the browser elsewhere.
  func webPage(_ url: Binding<URL?>) -> some View {
    modifier(WebPageShown(url: url))
  }
}

/// shows a web page while its address is set; see `View.webPage(_:)`.
private struct WebPageShown: ViewModifier {
  @Binding var url: URL?
  @Environment(\.openURL) private var openURL

  func body(content: Content) -> some View {
    #if os(iOS)
      content.sheet(
        item: Binding(get: { url.map(WebPage.init) }, set: { url = $0?.url })
      ) { shown in
        SafariView(url: shown.url).ignoresSafeArea()
      }
    #else
      content.onChange(of: url) { _, now in
        if let now {
          openURL(now)
          url = nil
        }
      }
    #endif
  }
}

/// lays its views out in rows, wrapping onto more when narrow, each row centered.
struct FlowingLinks: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = rows(subviews, width: proposal.width ?? .infinity)
    let height = rows.map { row in row.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0 }
      .reduce(0, +)
    let width =
      rows.map { row in row.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +) }.max() ?? 0
    return CGSize(width: min(width, proposal.width ?? width), height: height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    var top = bounds.minY
    for row in rows(subviews, width: bounds.width) {
      let sizes = row.map { $0.sizeThatFits(.unspecified) }
      let width = sizes.map(\.width).reduce(0, +)
      let height = sizes.map(\.height).max() ?? 0
      var left = bounds.midX - width / 2
      for (subview, size) in zip(row, sizes) {
        subview.place(at: CGPoint(x: left, y: top), proposal: ProposedViewSize(size))
        left += size.width
      }
      top += height
    }
  }

  private func rows(_ subviews: Subviews, width: CGFloat) -> [[LayoutSubviews.Element]] {
    var rows: [[LayoutSubviews.Element]] = [[]]
    var used: CGFloat = 0
    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if used + size.width > width, !(rows.last?.isEmpty ?? true) {
        rows.append([])
        used = 0
      }
      rows[rows.count - 1].append(subview)
      used += size.width
    }
    return rows
  }
}
