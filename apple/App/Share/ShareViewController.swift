import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// the share sheet's Inbox, which hands what was shared to the app.
///
/// it copies what was shared into the App Group container for the app, which opens it as a new
/// email when it next comes up, and says so on the app's paper, in its theme and light-or-dark
/// choice. iOS gives a share extension no supported way to bring its app up, so the user opens it.
final class ShareViewController: UIViewController {
  private let status = ShareStatus()

  override func viewDidLoad() {
    super.viewDidLoad()
    switch SharedLook.defaults.string(forKey: SharedLook.appearanceKey) {
    case "light": overrideUserInterfaceStyle = .light
    case "dark": overrideUserInterfaceStyle = .dark
    default: break
    }
    let theme = SharedLook.defaults.string(forKey: SharedLook.themeKey) ?? ""
    let confirmation = UIHostingController(
      rootView: ShareConfirmation(status: status, themeId: theme) { [weak self] in
        self?.extensionContext?.completeRequest(returningItems: nil)
      })
    addChild(confirmation)
    confirmation.view.frame = view.bounds
    confirmation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(confirmation.view)
    confirmation.didMove(toParent: self)
    let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
    Task {
      let saved = await save(items)
      status.message =
        saved
        ? "Saved for a new email. Open Inbox to finish it."
        : "Couldn't save this for Inbox."
      status.finished = true
    }
  }

  // copy `items` into a new share folder; false when it couldn't be written.
  private func save(_ items: [NSExtensionItem]) async -> Bool {
    guard let root = ShareInbox.root(), let folder = try? ShareInbox.newFolder(in: root) else {
      return false
    }
    var handoff = ShareHandoff()
    for item in items {
      if handoff.title.isEmpty, let title = item.attributedTitle?.string { handoff.title = title }
      if handoff.caption.isEmpty, let caption = item.attributedContentText?.string {
        handoff.caption = caption
      }
      for provider in item.attachments ?? [] {
        await take(provider, into: &handoff, folder: folder)
      }
    }
    do {
      try ShareInbox.finish(handoff, in: folder)
      return true
    } catch {
      ShareInbox.remove(folder)
      return false
    }
  }

  // one shared thing: a link or text is kept as it is, anything else copied as a file.
  private func take(_ provider: NSItemProvider, into handoff: inout ShareHandoff, folder: URL)
    async
  {
    let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
    let isText = types.contains { $0.conforms(to: .plainText) }
    let onlyText = types.allSatisfy { $0.conforms(to: .plainText) || !$0.conforms(to: .data) }
    if types.contains(.url), !types.contains(where: { $0.conforms(to: .fileURL) }),
      let url = await Self.loadURL(provider), !url.isFileURL
    {
      handoff.links.append(url.absoluteString)
    } else if isText, onlyText, let text = await Self.loadText(provider) {
      handoff.texts.append(text)
    } else if let file = await Self.copy(
      provider, types: types, index: handoff.files.count, into: folder)
    {
      handoff.files.append(file)
    }
  }

  private static func loadURL(_ provider: NSItemProvider) async -> URL? {
    await withCheckedContinuation { continuation in
      _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
    }
  }

  private static func loadText(_ provider: NSItemProvider) async -> String? {
    await withCheckedContinuation { continuation in
      _ = provider.loadObject(ofClass: String.self) { text, _ in
        continuation.resume(returning: text)
      }
    }
  }

  // the provider's file, copied into `folder` under a numbered name; nil when it gives none.
  private static func copy(
    _ provider: NSItemProvider, types: [UTType], index: Int, into folder: URL
  ) async -> ShareHandoff.File? {
    guard let type = types.first(where: { $0.conforms(to: .data) }) ?? types.first else {
      return nil
    }
    let suggestedName = provider.suggestedName
    return await withCheckedContinuation { continuation in
      _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
        // the file is gone once this returns, so it is copied here.
        guard let url else { return continuation.resume(returning: nil) }
        var name = suggestedName ?? url.lastPathComponent
        if (name as NSString).pathExtension.isEmpty, !url.pathExtension.isEmpty {
          name += "." + url.pathExtension
        }
        let stored = "\(index)-\(UUID().uuidString)"
        do {
          try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(stored))
          let mimeType =
            UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? type
            .preferredMIMEType
            ?? "application/octet-stream"
          continuation.resume(returning: .init(name: name, mimeType: mimeType, stored: stored))
        } catch {
          continuation.resume(returning: nil)
        }
      }
    }
  }
}

/// where saving what was shared has got to.
@MainActor @Observable final class ShareStatus {
  /// what the sheet says.
  var message = "Saving…"
  /// whether saving is over, so Done closes the sheet.
  var finished = false
}

/// the sheet: what happened to the share, and Done, in the app's colors.
struct ShareConfirmation: View {
  /// where saving has got to.
  var status: ShareStatus
  /// the app's theme id, the default when empty.
  var themeId: String
  /// closes the sheet.
  var onDone: () -> Void
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let paper = Paper(themeId: themeId, mode: scheme == .dark ? .dark : .light)
    ZStack {
      paper.page.ignoresSafeArea()
      VStack(spacing: 24) {
        Text(status.message)
          .font(.body)
          .foregroundStyle(paper.text)
          .multilineTextAlignment(.center)
        Button(action: onDone) {
          Text("Done").fontWeight(.semibold).foregroundStyle(paper.onAccent)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(paper.accent)
        .disabled(!status.finished)
      }
      .frame(maxWidth: 360)
      .padding(24)
    }
  }
}
