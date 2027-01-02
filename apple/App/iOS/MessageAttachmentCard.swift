import InboxCore
import PDFKit
import QuickLook
import SwiftUI
import UIKit

/// an attachment of an open message, as Android's.
///
/// images and PDFs show a preview (fetched once the card is on screen), then the name and size.
/// A tap opens it in Quick Look; a long press
/// offers Save and Share. Offline, a fetch that fails leaves the name and size and says it opens
/// once back online; it loads as usual then.
struct MessageAttachmentCard: View {
  /// the session's mail.
  var model: MailModel
  /// the message it belongs to.
  var messageId: String
  /// its place among the message's attachments.
  var index: Int
  /// the attachment.
  var attachment: MessageAttachment
  @State private var loading = false
  // a fetch failed for want of a network; cleared once the app is back online.
  @State private var waitingOnline = false
  @State private var previewFailed = false
  @State private var preview: UIImage?
  @State private var opened: URL?
  @State private var sharing: FileTarget?
  @State private var saving: FileTarget?
  @Environment(\.paper) private var paper

  // larger files aren't fetched just to show a preview.
  private static let maxPreviewBytes: Int64 = 10 * 1024 * 1024
  private nonisolated static let previewPixels: CGFloat = 720
  private static let pdfType = "application/pdf"

  private var name: String { model.attachmentName(attachment) }

  private var previewable: Bool {
    (attachment.mimeType.hasPrefix("image/") || attachment.mimeType == Self.pdfType)
      && attachment.size <= Self.maxPreviewBytes
  }

  private var showsPreview: Bool { previewable && !waitingOnline && !previewFailed }

  var body: some View {
    let shape = showsPreview ? AnyShape(RoundedRectangle(cornerRadius: 16)) : AnyShape(Capsule())
    Button {
      withFile { opened = $0 }
    } label: {
      VStack(spacing: 0) {
        if showsPreview {
          ZStack {
            paper.muted
            if let preview {
              Image(uiImage: preview).resizable().scaledToFill()
                .frame(height: 140, alignment: .top)
            }
          }
          .frame(maxWidth: .infinity)
          .frame(height: 140)
          .clipped()
        }
        row
      }
      .clipShape(shape)
      .overlay(shape.stroke(paper.border))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(loading)
    .accessibilityHint("Open")
    .contextMenu {
      Button("Save", systemImage: "square.and.arrow.down") {
        withFile(failure: "Couldn't save \(name)") { saving = FileTarget(url: $0) }
      }
      Button("Share", systemImage: "square.and.arrow.up") {
        withFile { sharing = FileTarget(url: $0) }
      }
    }
    .quickLookPreview($opened)
    .sheet(item: $sharing) { target in
      ShareSheet(url: target.url).presentationDetents([.medium, .large])
    }
    .sheet(item: $saving) { target in
      SavePicker(url: target.url) { model.sending.showNotice("Saved \(name)") }
        .ignoresSafeArea()
    }
    .task(id: model.offline) {
      if !model.offline { waitingOnline = false }
      await loadPreview()
    }
  }

  private var row: some View {
    HStack(spacing: 10) {
      if loading {
        ProgressView().controlSize(.small).tint(paper.accent).frame(width: 18, height: 18)
      } else {
        Image(systemName: "paperclip").font(.system(size: 15))
          .foregroundStyle(paper.textSecondary).frame(width: 18, height: 18)
      }
      if waitingOnline {
        VStack(alignment: .leading, spacing: 0) {
          Text(name).font(.subheadline).foregroundStyle(paper.text).lineLimit(1)
          Text("\(TimeFormat.formatSize(attachment.size)) · \(EmailHtml.opensOnline)")
            .font(.footnote).foregroundStyle(paper.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text(name).font(.subheadline).foregroundStyle(paper.text).lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        Text(TimeFormat.formatSize(attachment.size)).font(.footnote)
          .foregroundStyle(paper.textSecondary)
      }
    }
    .padding(.horizontal, 16)
    .frame(height: waitingOnline ? 56 : 48)
  }

  // fetches the file and hands it on; a failure for want of a network waits for the network,
  // any other says so after `failure`.
  private func withFile(failure: String? = nil, _ action: @escaping (URL) -> Void) {
    let failure = failure ?? "Couldn't open \(name)"
    loading = true
    Task {
      do {
        action(
          try await model.attachmentFile(messageId: messageId, index: index, attachment: attachment)
        )
      } catch {
        if model.isOffline(error) {
          waitingOnline = true
        } else {
          model.sending.showNotice("\(failure): \(error.localizedDescription)")
        }
      }
      loading = false
    }
  }

  private func loadPreview() async {
    guard showsPreview, preview == nil else { return }
    do {
      let file = try await model.attachmentFile(
        messageId: messageId, index: index, attachment: attachment)
      let isPdf = attachment.mimeType == Self.pdfType
      let image = await Task.detached { Self.previewImage(file, pdf: isPdf) }.value
      if let image { preview = image } else { previewFailed = true }
    } catch is CancellationError {
    } catch {
      if model.isOffline(error) { waitingOnline = true } else { previewFailed = true }
    }
  }

  // an image scaled down, or a PDF's first page on white, as wide as the preview; nil for one
  // that can't be read (a password, say).
  private nonisolated static func previewImage(_ file: URL, pdf: Bool) -> UIImage? {
    let size = CGSize(width: previewPixels, height: previewPixels)
    if pdf {
      guard let page = PDFDocument(url: file)?.page(at: 0) else { return nil }
      let bounds = page.bounds(for: .mediaBox)
      guard bounds.width > 0 else { return nil }
      let height = max(1, previewPixels * bounds.height / bounds.width)
      return page.thumbnail(of: CGSize(width: previewPixels, height: height), for: .mediaBox)
    } else {
      return UIImage(contentsOfFile: file.path)?.preparingThumbnail(of: size)
    }
  }
}

/// a file to share or save, for a sheet.
private struct FileTarget: Identifiable {
  let id = UUID()
  /// the file.
  var url: URL
}

/// the system's share sheet for a file.
private struct ShareSheet: UIViewControllerRepresentable {
  /// the file shared.
  var url: URL

  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }

  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// the system's picker for where to save a copy of a file.
private struct SavePicker: UIViewControllerRepresentable {
  /// the file saved.
  var url: URL
  /// hears that it was saved.
  var onSaved: () -> Void

  /// hears the picker's answer.
  final class Coordinator: NSObject, UIDocumentPickerDelegate {
    /// what it reports to.
    var onSaved: () -> Void

    init(onSaved: @escaping () -> Void) { self.onSaved = onSaved }

    func documentPicker(
      _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
    ) {
      onSaved()
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(onSaved: onSaved) }

  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
