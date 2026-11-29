import Foundation
import InboxCore
import Testing

@testable import Inbox

/// mail links and shares from other apps: what they open as, the share extension's handoff
/// folder, and the new email they start on the demo's mail.
@MainActor
@Suite struct InboundComposeTests {
  private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "shares-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  @Test func mailLinkOpensItsFields() throws {
    let url = try #require(
      URL(string: "mailto:ana@example.com?cc=bo@example.com&subject=Hi%0Athere&body=Yo"))
    let request = try #require(InboundCompose.link(url))
    #expect(
      request.prefill
        == ComposePrefill(
          to: [Mailbox(name: "", email: "ana@example.com")],
          cc: [Mailbox(name: "", email: "bo@example.com")], subject: "Hi there", body: "Yo"))
    #expect(request.files.isEmpty)
    #expect(request.folder == nil)
    #expect(InboundCompose.link(try #require(URL(string: "https://example.com"))) == nil)
  }

  @Test func safariPageTitleIsTheSubject() {
    let folder = URL(fileURLWithPath: "/tmp/share")
    let request = InboundCompose.share(
      ShareHandoff(caption: "Example Domain", links: ["https://example.com"]), folder: folder)
    #expect(
      request.prefill == ComposePrefill(subject: "Example Domain", body: "https://example.com"))
    #expect(request.folder == folder)
  }

  @Test func sharedTextAndLinksFillTheBodyOnce() {
    let request = InboundCompose.share(
      ShareHandoff(
        caption: "Look at this\nplease", texts: ["Read https://example.com/a", "  "],
        links: ["https://example.com/a", "https://example.com/b"]),
      folder: URL(fileURLWithPath: "/tmp/share"))
    #expect(request.prefill.subject == "")
    #expect(
      request.prefill.body
        == "Look at this\nplease\n\nRead https://example.com/a\n\nhttps://example.com/b")
  }

  @Test func sharedMailLinkAndTitleMerge() {
    let request = InboundCompose.share(
      ShareHandoff(
        title: "From share", texts: ["Shared text"],
        links: ["mailto:a@example.com?subject=From%20link&body=Link%20body"]),
      folder: URL(fileURLWithPath: "/tmp/share"))
    #expect(
      request.prefill
        == ComposePrefill(
          to: [Mailbox(name: "", email: "a@example.com")], subject: "From share",
          body: "Link body\n\nShared text"))
  }

  @Test func sharedFilesPointIntoTheFolder() {
    let folder = URL(fileURLWithPath: "/tmp/share")
    let request = InboundCompose.share(
      ShareHandoff(files: [.init(name: "a.pdf", mimeType: "application/pdf", stored: "0-x")]),
      folder: folder)
    #expect(
      request.files == [
        SharedFile(
          name: "a.pdf", mimeType: "application/pdf", url: folder.appendingPathComponent("0-x"))
      ])
  }

  @Test func onlyFinishedSharesWaitOldestFirst() throws {
    let root = try temporaryRoot()
    defer { ShareInbox.remove(root) }
    let first = try ShareInbox.newFolder(in: root)
    try ShareInbox.finish(ShareHandoff(title: "One"), in: first)
    _ = try ShareInbox.newFolder(in: root)
    let third = try ShareInbox.newFolder(in: root)
    try ShareInbox.finish(ShareHandoff(title: "Three"), in: third)
    let waiting = ShareInbox.waiting(in: root)
    #expect(waiting.map(\.handoff.title) == ["One", "Three"])
    ShareInbox.remove(first)
    #expect(ShareInbox.waiting(in: root).map(\.handoff.title) == ["Three"])
  }

  @Test func onlyLongUnfinishedSharesAreRemoved() throws {
    let root = try temporaryRoot()
    defer { ShareInbox.remove(root) }
    let finished = try ShareInbox.newFolder(in: root)
    try ShareInbox.finish(ShareHandoff(title: "Done"), in: finished)
    let copying = try ShareInbox.newFolder(in: root)
    ShareInbox.removeAbandoned(in: root)
    #expect(FileManager.default.fileExists(atPath: copying.path))
    ShareInbox.removeAbandoned(in: root, now: Date().addingTimeInterval(2 * 60 * 60))
    #expect(!FileManager.default.fileExists(atPath: copying.path))
    #expect(ShareInbox.waiting(in: root).map(\.handoff.title) == ["Done"])
  }

  @Test func newerShareDropsTheOneWaiting() throws {
    let root = try temporaryRoot()
    defer { ShareInbox.remove(root) }
    let app = AppModel(arguments: ["-demo"])
    let older = try ShareInbox.newFolder(in: root)
    try ShareInbox.finish(ShareHandoff(title: "Older"), in: older)
    app.takeShares(in: root)
    let newer = try ShareInbox.newFolder(in: root)
    try ShareInbox.finish(ShareHandoff(title: "Newer"), in: newer)
    app.takeShares(in: root)
    #expect(!FileManager.default.fileExists(atPath: older.path))
    let taken = try #require(app.takeInbound())
    #expect(taken.prefill.subject == "Newer")
    // taking it leaves its files for the composer, and a share taken once isn't taken again.
    #expect(FileManager.default.fileExists(atPath: newer.path))
    app.takeShares(in: root)
    #expect(app.takeInbound() == nil)
  }

  @Test func composeFromFillsANewEmailAndAttachesFiles() async throws {
    let root = try temporaryRoot()
    defer { ShareInbox.remove(root) }
    let file = root.appendingPathComponent("note")
    try Data("hello".utf8).write(to: file)
    let model = MailModel(backend: DemoBackend())
    let prefill = ComposePrefill(
      to: [Mailbox(name: "Ana", email: "ana@example.com")], subject: "Notes", body: "See file")
    await withCheckedContinuation { continuation in
      model.sending.composeFrom(
        prefill,
        files: [
          SharedFile(name: "note.txt", mimeType: "text/plain", url: file),
          SharedFile(
            name: "gone.txt", mimeType: "text/plain", url: root.appendingPathComponent("gone")),
        ]
      ) { continuation.resume() }
    }
    let draft = try #require(model.sending.composer?.draft)
    #expect(draft.to == [Person(name: "Ana", email: "ana@example.com")])
    #expect(draft.subject == "Notes")
    #expect(draft.body == "See file")
    let files = model.sending.takeFetched(draft.localId)
    #expect(files.map(\.filename) == ["note.txt"])
    #expect(files.first?.data == Data("hello".utf8))
    #expect(model.sending.fetching[draft.localId] == nil)
    #expect(model.sending.notice == .info("Couldn't add gone.txt"))
  }
}
