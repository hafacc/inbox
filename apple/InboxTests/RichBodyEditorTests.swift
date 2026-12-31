import Foundation
import InboxCore
import Testing
import UIKit

@testable import Inbox

/// a class in the test bundle, to find the bundle by.
private final class TestBundleMarker {}

/// the repo's `shared/testdata/rich-fixtures.json`, the cases web and Android run too, which
/// `project.yml` copies into the test bundle, as Xcode Cloud runs the tests on a machine without
/// the repo.
private let richFixtures = Bundle(for: TestBundleMarker.self)
  .url(forResource: "rich-fixtures", withExtension: "json")!

/// the fixture sections the composer's body runs.
private struct RichFixtures: Decodable {
  /// markdown loaded into the editor.
  let markdown: [MarkdownCase]
  /// markdown typed into the editor.
  let typing: [TypingCase]
  /// link edits.
  let links: [LinkCase]

  /// markdown and the blocks the editor holds for it.
  struct MarkdownCase: Decodable {
    /// the case's name.
    let name: String
    /// what is loaded.
    let markdown: String
    /// what the editor holds.
    let blocks: [RichBlock]
  }

  /// keys typed and the HTML and markdown they make.
  struct TypingCase: Decodable {
    /// the case's name.
    let name: String
    /// what is typed, a key at a time, "\n" as Enter.
    let typed: String
    /// the HTML of what the editor holds.
    let html: String
    /// the markdown of what the editor holds.
    let text: String
  }

  /// a link edit through the link dialog.
  struct LinkCase: Decodable {
    /// the case's name.
    let name: String
    /// one paragraph, loaded.
    let markdown: String
    /// the selection, offsets into the paragraph.
    let select: [Int]
    /// what the dialog opens with.
    let dialog: Dialog
    /// the text it is saved with.
    let text: String?
    /// the address it is saved with.
    let href: String?
    /// whether the link is removed instead.
    let remove: Bool?
    /// the markdown after.
    let expect: String
  }

  /// what the link dialog opens for.
  struct Dialog: Decodable {
    /// what it is for.
    let mode: LinkMode
    /// the words it starts with.
    let text: String
    /// the address it starts with.
    let href: String
  }
}

private func loadFixtures() throws -> RichFixtures {
  try JSONDecoder().decode(RichFixtures.self, from: Data(contentsOf: richFixtures))
}

/// the composer's body editor runs `shared/testdata/rich-fixtures.json` as Android's does:
/// loading markdown, typing it a key at a time, and editing links.
@MainActor
struct RichBodyEditorTests {
  private func editor() -> RichBodyTextView {
    let view = RichBodyTextView()
    view.frame = CGRect(x: 0, y: 0, width: 360, height: 400)
    return view
  }

  @Test func loadingMarkdownHoldsItsBlocks() throws {
    for testCase in try loadFixtures().markdown {
      let view = editor()
      view.load(markdown: testCase.markdown, bareLinks: true)
      #expect(view.body.blocks() == testCase.blocks, Comment(rawValue: testCase.name))
    }
  }

  // a load that rewrites the markdown (a bare address made a link) still matches what was
  // handed in, so a redraw doesn't load it again and move the caret.
  @Test func remembersTheMarkdownHandedInAcrossItsRewriting() {
    let view = editor()
    let given = "Find me at https://example.com"
    view.load(markdown: given, bareLinks: true)
    #expect(view.markdown != given)
    #expect(view.boundMarkdown == given)
    view.selectedRange = NSRange(location: 4, length: 0)
    view.insertText("d")
    #expect(view.boundMarkdown == view.markdown)
  }

  @Test func typingMarkdownStylesItAsOnWeb() throws {
    var failures: [String] = []
    for testCase in try loadFixtures().typing {
      let view = editor()
      view.load(markdown: "")
      for character in testCase.typed {
        view.insertText(String(character))
      }
      let blocks = view.body.blocks()
      let html = ComposeMarkdown.normalizeHtml(RichText.richToHtml(blocks))
      let text = RichText.richToMarkdown(blocks)
      if html != ComposeMarkdown.normalizeHtml(testCase.html) || text != testCase.text
        || view.markdown != text
      {
        failures.append("\(testCase.name): html \(html), text \(text.debugDescription)")
      }
    }
    #expect(failures.isEmpty, Comment(rawValue: failures.joined(separator: "\n")))
  }

  @Test func linkDialogEditsLinks() throws {
    for testCase in try loadFixtures().links {
      let view = editor()
      view.load(markdown: testCase.markdown)
      let name = Comment(rawValue: testCase.name)
      let selection = NSRange(
        location: testCase.select[0], length: testCase.select[1] - testCase.select[0])
      let edit = try #require(view.body.linkEdit(selection: selection), name)
      #expect(edit.request.mode == testCase.dialog.mode, name)
      #expect(edit.request.text == testCase.dialog.text, name)
      #expect(edit.request.href == testCase.dialog.href, name)
      if testCase.remove == true {
        view.removeLink(edit)
      } else {
        view.saveLink(edit, words: testCase.text ?? "", href: testCase.href ?? "")
      }
      #expect(view.markdown == testCase.expect, name)
    }
  }

  private func imageEditor(_ markdown: String) -> RichBodyTextView {
    let view = editor()
    view.body.showsImages = true
    view.load(markdown: markdown)
    return view
  }

  @Test func anImageShowsAsOneCharacterAndKeepsItsMarkdown() {
    let markdown = "see ![beach](cid:1@inbox) here\n*bold* `![x](cid:2@inbox)`"
    let view = imageEditor(markdown)
    #expect(view.textStorage.string.hasPrefix("see \u{FFFC} here"))
    #expect(!view.textStorage.string.contains("cid:1@inbox"))
    #expect(view.textStorage.string.contains("cid:2@inbox"))
    #expect(view.textStorage.attribute(.attachment, at: 4, effectiveRange: nil) != nil)
    #expect(view.markdown == markdown)
    #expect(
      RichText.richToHtml(view.body.blocks()).contains("<img src=\"cid:1@inbox\" alt=\"beach\">"))
  }

  @Test func boldAroundAnImageIsKept() {
    let view = imageEditor("a ![b](cid:1@inbox) c")
    view.selectedRange = NSRange(location: 0, length: 5)
    view.toggle(.bold)
    #expect(view.markdown == "*a ![b](cid:1@inbox) c*")
  }

  @Test func withoutImagesTheMarkdownShowsAsText() {
    let view = editor()
    view.load(markdown: "![beach](cid:1@inbox)")
    #expect(view.textStorage.string == "![beach](cid:1@inbox)")
  }

  @Test func deletingAnImageTakesItOut() {
    let view = imageEditor("a![b](cid:1@inbox)c")
    view.selectedRange = NSRange(location: 2, length: 0)
    view.deleteBackward()
    #expect(view.markdown == "ac")
  }

  @Test func imagesGoInAtTheCaretALineApiece() {
    let view = imageEditor("hello world")
    view.selectedRange = NSRange(location: 5, length: 0)
    view.insertImages([("a", "1@inbox"), ("b", "2@inbox")])
    #expect(view.markdown == "hello\n![a](cid:1@inbox)\n![b](cid:2@inbox)\n world")
    #expect(
      (view.textStorage.string as NSString).substring(from: view.selectedRange.location)
        == " world")
  }

  @Test func imagesAtTheEndLeaveAnEmptyLineForTheCaret() {
    let view = imageEditor("- item")
    view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
    view.insertImages([("a", "1@inbox")])
    #expect(view.markdown == "- item\n![a](cid:1@inbox)\n")
    #expect(view.selectedRange.location == view.textStorage.length)
  }

  @Test func linkingWordsBesideAnImageKeepsTheImage() throws {
    let view = imageEditor("![a](cid:1@inbox) see this")
    let edit = try #require(view.body.linkEdit(selection: NSRange(location: 2, length: 3)))
    #expect(edit.request.text == "see")
    view.saveLink(edit, words: "see", href: "https://example.com")
    #expect(view.markdown == "![a](cid:1@inbox) [see](https://example.com) this")
    #expect(!view.textStorage.string.contains("cid:"))
  }
}
