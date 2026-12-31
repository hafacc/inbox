import Foundation

/// what another app shared, as the share extension hands it to the app: text, links and files,
/// kept in a folder of its own in the App Group container until the app opens it as a new email.
struct ShareHandoff: Codable, Equatable, Sendable {
  /// a shared file, copied into the share's folder.
  struct File: Codable, Equatable, Sendable {
    /// the file's name, as the sharing app gave it.
    var name: String
    /// content type, such as `application/pdf`.
    var mimeType: String
    /// the copy's name in the share's folder.
    var stored: String
  }

  /// the shared item's title, empty when it has none.
  var title = ""
  /// the text the share sheet shows for the item (Safari's page title), empty when none.
  var caption = ""
  /// text shared, in order.
  var texts: [String] = []
  /// links shared that aren't files (web pages, `mailto:` links), in order.
  var links: [String] = []
  /// files shared, in order.
  var files: [File] = []
}

/// the App Group folder shares wait in, one folder each, for the app to take.
enum ShareInbox {
  /// the App Group the app and its share extension share.
  static var appGroup: String {
    Bundle.main.object(forInfoDictionaryKey: "InboxAppGroup") as? String ?? "group.cc.hafa.inbox"
  }

  /// the folder shares wait in, or nil when the App Group isn't there.
  static func root() -> URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
      .appendingPathComponent("Shares", isDirectory: true)
  }

  private static let manifestName = "share.json"

  /// a new, empty folder in `root` for one share; its name sorts by when it was made.
  static func newFolder(in root: URL) throws -> URL {
    let stamp = String(format: "%015.0f", Date().timeIntervalSince1970 * 1000)
    let folder = root.appendingPathComponent("\(stamp)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// write `handoff` into `folder` last, once its files are there, so the app takes only whole
  /// shares.
  static func finish(_ handoff: ShareHandoff, in folder: URL) throws {
    try JSONEncoder().encode(handoff).write(
      to: folder.appendingPathComponent(manifestName), options: .atomic)
  }

  /// the whole shares waiting in `root`, oldest first.
  static func waiting(in root: URL) -> [(folder: URL, handoff: ShareHandoff)] {
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { folder in
      guard let data = try? Data(contentsOf: folder.appendingPathComponent(manifestName)),
        let handoff = try? JSONDecoder().decode(ShareHandoff.self, from: data)
      else { return nil }
      return (folder, handoff)
    }
  }

  /// how long a folder may go without its manifest before it counts as a share cut off midway.
  static let abandonedAfter: TimeInterval = 60 * 60

  /// remove the folders in `root` whose share was cut off before its manifest was written (the
  /// extension killed or swiped away mid-copy): no manifest, and made over ``abandonedAfter``
  /// before `now`, by the stamp their name starts with.
  static func removeAbandoned(in root: URL, now: Date = Date()) {
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    let cutoffMs = (now.timeIntervalSince1970 - abandonedAfter) * 1000
    for folder in folders {
      guard
        let stampMs = folder.lastPathComponent.split(separator: "-").first.flatMap({
          Double($0)
        }),
        stampMs < cutoffMs,
        !FileManager.default.fileExists(atPath: folder.appendingPathComponent(manifestName).path)
      else { continue }
      remove(folder)
    }
  }

  /// remove a share's folder and the files in it.
  static func remove(_ folder: URL) {
    try? FileManager.default.removeItem(at: folder)
  }
}
