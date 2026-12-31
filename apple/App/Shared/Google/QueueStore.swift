import Foundation
import InboxCore

/// what waits on this device for Gmail: thread label changes and label or filter edits, in the
/// order they were made.
struct QueuedWork: Codable, Equatable, Sendable {
  /// label changes to threads (InboxCore's `OfflineQueue`).
  var changes: [LabelChange] = []
  /// label and filter edits (InboxCore's `AccountQueue`).
  var accountChanges: [AccountChange] = []
}

/// where one account's queued work is kept, as Android's `queue` and `accountQueue` tables: a file
/// in Application Support under `queue/<account>.json`, readable by background work after the
/// first unlock, or memory alone for no account.
///
/// It lives apart from the saved copy of mail so a sign-out forced by lost Gmail access can keep
/// it for the account's next sign-in. One account's work at most is kept: signing in to another
/// drops it (``dropOthers(keeping:)``). A file that can't be read is left as it is and not saved
/// over, as Android leaves its unreadable queue.
actor QueueStore {
  private let file: URL?
  private var memory = QueuedWork()
  private var unreadable = false
  private static let folder = URL.applicationSupportDirectory.appending(path: "queue")

  /// the store for `account` (the Firebase uid), or memory alone holding `held` when nil.
  init(account: String?, held: QueuedWork = QueuedWork()) {
    file = account.map(Self.file(for:))
    memory = held
  }

  private static func file(for account: String) -> URL {
    let name = account.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account"
    return folder.appending(path: "\(name).json")
  }

  /// the work kept; none when nothing was, or it couldn't be read (and then nothing is saved).
  func load() -> QueuedWork {
    guard let file else { return memory }
    guard FileManager.default.fileExists(atPath: file.path()) else { return QueuedWork() }
    guard let data = try? Data(contentsOf: file),
      let work = try? JSONDecoder().decode(QueuedWork.self, from: data)
    else {
      unreadable = true
      return QueuedWork()
    }
    return work
  }

  /// keep `work` in place of what was kept; nothing is written once the queue empties, nor over
  /// a file that couldn't be read.
  func save(_ work: QueuedWork) {
    guard let file else {
      memory = work
      return
    }
    guard !unreadable else { return }
    if work == QueuedWork() {
      try? FileManager.default.removeItem(at: file)
    } else if let data = try? JSONEncoder().encode(work) {
      try? FileManager.default.createDirectory(
        at: Self.folder, withIntermediateDirectories: true)
      try? data.write(
        to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
  }

  /// forget the work kept.
  func delete() {
    memory = QueuedWork()
    if let file { try? FileManager.default.removeItem(at: file) }
  }

  /// drop the work kept for every account but `account` (every account when nil).
  static func dropOthers(keeping account: String?) {
    let kept = account.map { file(for: $0).lastPathComponent }
    let files =
      (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
    for other in files where other.lastPathComponent != kept {
      try? FileManager.default.removeItem(at: other)
    }
  }
}
