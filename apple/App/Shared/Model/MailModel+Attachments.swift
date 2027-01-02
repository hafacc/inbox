import Foundation
import InboxCore

extension MailModel {
  /// an attachment's bytes: its own data, else fetched from Gmail; decoded off the main thread.
  func attachmentData(messageId: String, attachment: MessageAttachment) async throws -> Data {
    let encoded = try await attachmentText(messageId: messageId, attachment: attachment)
    return await Task.detached { Data(Mime.decodeBase64Url(encoded)) }.value
  }

  // an attachment's bytes as base64url: its own data, else fetched from Gmail.
  private func attachmentText(messageId: String, attachment: MessageAttachment) async throws
    -> String
  {
    if let data = attachment.data {
      return data
    } else if let attachmentId = attachment.attachmentId {
      return try await backend.attachment(messageId: messageId, attachmentId: attachmentId)
    } else {
      throw URLError(.zeroByteResource)
    }
  }

  /// an attachment as a file in the caches, fetched once, for opening, sharing and saving.
  ///
  /// kept by message and position, as Android keeps it: Gmail's attachment ids change between
  /// fetches.
  func attachmentFile(messageId: String, index: Int, attachment: MessageAttachment) async throws
    -> URL
  {
    let name = attachmentName(attachment).replacing(/[\/\\]/, with: "_")
    let folder = Self.attachmentsFolder.appending(path: "\(messageId)/\(index)")
    let file = folder.appending(path: name)
    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    if size > 0 { return file }
    let encoded = try await attachmentText(messageId: messageId, attachment: attachment)
    try await Task.detached {
      let data = Data(Mime.decodeBase64Url(encoded))
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      // written aside and moved in whole, so a preview and an Open at once never read half a file.
      try data.write(to: file, options: .atomic)
    }.value
    return file
  }

  /// where opened attachments are kept, in the caches.
  nonisolated static let attachmentsFolder = URL.cachesDirectory.appending(path: "attachments")

  /// the name an attachment shows and saves under.
  func attachmentName(_ attachment: MessageAttachment) -> String {
    attachment.filename.isEmpty ? "attachment" : attachment.filename
  }

  /// whether a failure was for want of a network, so the card waits to be back online.
  func isOffline(_ error: Error) -> Bool { backend.isOffline(error) }
}
