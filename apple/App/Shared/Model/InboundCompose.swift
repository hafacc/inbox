import Foundation
import InboxCore

/// a file another app shared, waiting to be attached.
struct SharedFile: Sendable, Equatable {
  /// the file's name.
  var name: String
  /// content type.
  var mimeType: String
  /// where it waits.
  var url: URL
}

/// a new message another app asked for, as Android's `ComposeRequest`: what it starts with, the
/// files to attach, and the share's folder, removed once they are read.
struct InboundCompose: Identifiable, Equatable {
  /// what the message starts with.
  var prefill: ComposePrefill
  /// files to attach.
  var files: [SharedFile] = []
  /// the share's folder in the App Group container, for a share.
  var folder: URL?
  /// each request's own id.
  let id = UUID()

  /// the new message a `mailto:` link asks for, or nil when `url` isn't one.
  static func link(_ url: URL) -> InboundCompose? {
    Prefill.mailto(url.absoluteString).map { InboundCompose(prefill: $0) }
  }

  /// the new message a share asks for, as Android's share intent: a shared `mailto:` link's
  /// fields; the title as the subject, or a one-line caption beside a web link (Safari's page
  /// title, which Chrome sends Android as the subject); and the text and web links, each once, as
  /// the body.
  static func share(_ handoff: ShareHandoff, folder: URL) -> InboundCompose {
    let link = handoff.links.lazy.compactMap(Prefill.mailto).first
    let webLinks = handoff.links.filter { Prefill.mailto($0) == nil }
    let caption = handoff.caption.trimmingCharacters(in: .whitespacesAndNewlines)
    let captionIsTitle =
      handoff.title.isEmpty && !webLinks.isEmpty && handoff.texts.isEmpty
      && !caption.contains(where: \.isNewline)
    var parts: [String] = []
    for part in (captionIsTitle ? [] : [caption]) + handoff.texts + webLinks {
      let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
      // a link often comes as both text and a link.
      if !trimmed.isEmpty, !parts.contains(where: { $0.contains(trimmed) }) {
        parts.append(trimmed)
      }
    }
    let share = ComposePrefill(
      subject: captionIsTitle ? caption : handoff.title, body: parts.joined(separator: "\n\n"))
    return InboundCompose(
      prefill: Prefill.merge(link, share),
      files: handoff.files.map { file in
        SharedFile(
          name: file.name, mimeType: file.mimeType,
          url: folder.appendingPathComponent(file.stored))
      },
      folder: folder)
  }
}
