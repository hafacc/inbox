import Testing

@testable import InboxCore

/// android's `EmailHtmlTest` (wide layouts) and `RemoteImagesTest` (absolute images) cases.
@Suite struct WideMailTests {
  @Test func wideLayoutsAreNarrowedToTheView() {
    let fitted = EmailHtml.fitWideLayouts(
      "<table width=\"600\"><tr><td style=\"min-width: 600px;color:red\">A</td></tr></table>"
        + "<div style=\"width:300px\">B</div><table><tr><td width=\"250\">C</td>"
        + "<td width=\"250\">D</td></tr></table>",
      viewWidth: 360)
    let fill = "min-width:0!important;max-width:100%!important"
    #expect(fitted.contains("<table width=\"600\" style=\"width:100%!important;\(fill)\">"))
    #expect(fitted.contains("style=\"min-width: 600px;color:red;width:auto!important;\(fill)\""))
    #expect(fitted.contains("<div style=\"width:300px\">B</div>"))
    #expect(
      fitted.contains(
        "<table style=\"width:100%!important;\(fill)\"><tbody><tr><td width=\"250\">C</td>"))
  }

  @Test func mailThatFitsOrAnUnmeasuredViewIsLeftAlone() {
    let html = "<table width=\"100%\"><tr><td style=\"max-width:600px\">A</td></tr></table>"
    #expect(EmailHtml.fitWideLayouts(html, viewWidth: 360) == html)
    #expect(
      EmailHtml.fitWideLayouts("<table width=\"600\"></table>", viewWidth: 0)
        == "<table width=\"600\"></table>")
  }

  private let html =
    "<style>.h{background:url(https://cdn.example/hero.png)}</style>"
    + "<img src=\"https://cdn.example/a.png?x=1&amp;y=2\" alt=\"a\">"
    + "<img src=\"//cdn.example/b.png\">"
    + "<img srcset=\"https://cdn.example/c.png 1x, https://cdn.example/d.png 2x\" "
    + "src=\"https://cdn.example/c.png\">"
    + "<table background=\"https://cdn.example/bg.png\"><tr>"
    + "<td style=\"background-image:url('http://cdn.example/td.png')\">x</td></tr></table>"
    + "<img src=\"data:image/png;base64,AAAA\"><img src=\"https://cdn.example/a.png?x=1&amp;y=2\">"

  @Test func shownImagesLoadFromAbsoluteUrls() {
    let shown = EmailHtml.absoluteImages(html)
    #expect(shown.contains("src=\"https://cdn.example/b.png\""))
    #expect(!shown.contains("\"//cdn.example"))
    #expect(shown.contains("src=\"data:image/png;base64,AAAA\""))
    #expect(shown.contains("https://cdn.example/d.png 2x"))
    #expect(shown.contains("url('http://cdn.example/td.png')"))
    #expect(
      EmailHtml.cleanMessageHtml(html, cidUrls: [:]).remoteImageUrls
        == EmailHtml.cleanMessageHtml(shown, cidUrls: [:]).remoteImageUrls)
  }

  @Test func protocolRelativeSrcsetAndCssBecomeHttps() {
    let shown = EmailHtml.absoluteImages(
      "<img srcset=\"//cdn.example/a.png 1x\"><p style=\"background:url(//cdn.example/b.png)\">x</p>"
    )
    #expect(shown.contains("srcset=\"https://cdn.example/a.png 1x\""))
    #expect(shown.contains("url('https://cdn.example/b.png')"))
  }

  @Test func imagesOfOtherSchemesAreDropped() {
    let shown = EmailHtml.absoluteImages("<img src=\"ftp://x.example/a.png\" alt=\"a\"><p>x</p>")
    #expect(!shown.contains("ftp:"))
    #expect(shown.contains("<p>x</p>"))
  }
}
