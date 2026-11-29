import Foundation
import InboxCore
import Observation
import Synchronization

/// where a cached key came from.
enum KeySource: String, Codable, Sendable {
  case autocrypt
  case wkd
  case vks
}

/// what looking up an address's key gave: a key and where from, a definite "none", or no answer
/// (offline, server trouble).
enum KeyAnswer: Sendable, Equatable {
  case found(String, KeySource)
  case none
  case unreachable
}

/// an address's key as far as a send can tell within its wait: a key, a definite "none", or
/// unknown (offline with nothing cached, or the lookup was too slow).
enum KeyCheck: Sendable, Equatable {
  case found(String)
  case none
  case unknown
}

/// one address's entry in the device's key cache.
struct CachedKey: Codable, Sendable, Hashable {
  /// the armored key, or nil when none was found.
  var key: String?
  /// where it came from.
  var source: KeySource
  /// when it was looked up or set, epoch milliseconds.
  var fetchedAt: Int64
  /// when the message whose Autocrypt header set it arrived, epoch milliseconds; 0 for none.
  var seenAt: Int64
}

/// where the key cache lives on the device.
protocol KeyCacheStore: Sendable {
  /// every entry, by lower-cased address.
  func load() -> [String: CachedKey]
  /// keep every entry.
  func save(_ entries: [String: CachedKey])
  /// forget the cache.
  func delete()
}

/// the key cache as a small file in Application Support, readable after the first unlock.
struct FileKeyCache: KeyCacheStore {
  /// the account it caches keys for, the Firebase uid.
  var account: String

  private static var folder: URL {
    URL.applicationSupportDirectory.appending(path: "pgp", directoryHint: .isDirectory)
  }

  private var file: URL {
    let safe = account.filter { $0.isLetter || $0.isNumber }
    return Self.folder.appending(path: "keys-\(safe).json")
  }

  func load() -> [String: CachedKey] {
    (try? Data(contentsOf: file)).flatMap {
      try? JSONDecoder().decode([String: CachedKey].self, from: $0)
    } ?? [:]
  }

  func save(_ entries: [String: CachedKey]) {
    guard let data = try? JSONEncoder().encode(entries) else { return }
    try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
    try? data.write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  func delete() {
    try? FileManager.default.removeItem(at: file)
  }

  /// forget every account's cache on this device, as signing out does.
  static func deleteAll() {
    try? FileManager.default.removeItem(at: folder)
  }
}

/// a key cache kept in memory only, for the demo.
final class MemoryKeyCache: KeyCacheStore, @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [String: CachedKey] = [:]

  func load() -> [String: CachedKey] { lock.withLock { entries } }

  func save(_ entries: [String: CachedKey]) { lock.withLock { self.entries = entries } }

  func delete() { lock.withLock { entries = [:] } }
}

/// recipients' OpenPGP keys, as Android's `KeyDirectory`.
///
/// see docs/pgp-contract.md "Looking up recipients' keys". The device's cache comes first, then
/// `lookup` (WKD, then keys.openpgp.org). A found key is reused for 7 days and a miss for 1 day;
/// Autocrypt headers on incoming mail set a sender's key directly.
@MainActor
@Observable
final class KeyDirectory {
  /// lower-cased address to armored key (nil for none), for the addresses looked up so far.
  private(set) var known: [String: String?] = [:]

  @ObservationIgnored private let store: any KeyCacheStore
  @ObservationIgnored private let fetch: @MainActor (String) async -> KeyAnswer
  @ObservationIgnored private let clock: any Clock<Duration>
  @ObservationIgnored private var entries: [String: CachedKey]
  @ObservationIgnored private var pending: [String: Task<Looked, Never>] = [:]

  private static let dayMs: Int64 = 24 * 60 * 60 * 1000
  private static let foundKeepMs = 7 * dayMs
  private static let missKeepMs = dayMs
  /// how long a send waits for recipients' key lookups before deciding without them.
  static let sendLookupWait: Duration = .seconds(3)

  // one lookup's answer; `known` is false when it couldn't tell and nothing was cached.
  private struct Looked: Sendable {
    var key: String?
    var known: Bool
  }

  /// a directory caching in `store`, looking up what it lacks with `fetch` and timing a send's
  /// wait on `clock`.
  init(
    store: any KeyCacheStore, clock: any Clock<Duration> = ContinuousClock(),
    fetch: @escaping @MainActor (String) async -> KeyAnswer
  ) {
    self.store = store
    self.clock = clock
    self.fetch = fetch
    entries = store.load()
  }

  private func save(_ address: String, _ entry: CachedKey) {
    entries[address] = entry
    known[address] = entry.key
    store.save(entries)
  }

  /// the cached key for an address whatever its age, without the network.
  func cached(_ address: String) -> String? {
    entries[PlainAddress.addressKey(address)]?.key
  }

  /// an address's key: the cache while fresh, else looked up; nil when none was found.
  ///
  /// lookups of one address run once at a time.
  func lookup(_ address: String) async -> String? {
    let wanted = PlainAddress.addressKey(address)
    guard wanted.contains("@") else { return nil }
    return await looking(wanted).value.key
  }

  /// an address's key as far as can be told within `wait`, so a send never waits out a slow
  /// network.
  ///
  /// a fresh cached answer comes at once, else a lookup's; when the lookup can't tell (offline)
  /// or is slower, the cached entry of any age, else unknown. The lookup goes on and fills the
  /// cache.
  func keyWithin(_ address: String, wait: Duration = sendLookupWait) async -> KeyCheck {
    let wanted = PlainAddress.addressKey(address)
    guard wanted.contains("@") else { return .none }
    let task = looking(wanted)
    let clock = clock
    // not a task group, which would wait for the lookup to end before returning.
    let looked = await withCheckedContinuation {
      (continuation: CheckedContinuation<Looked?, Never>) in
      let first = FirstAnswer(continuation)
      let timer = Task {
        try? await clock.sleep(for: wait)
        first.give(nil)
      }
      Task {
        let value = await task.value
        timer.cancel()
        first.give(value)
      }
    }
    if let looked {
      return looked.known ? (looked.key.map { .found($0) } ?? .none) : .unknown
    } else if let entry = entries[wanted] {
      return entry.key.map { .found($0) } ?? .none
    } else {
      return .unknown
    }
  }

  // the lookup of an address under way, started when there is none.
  private func looking(_ address: String) -> Task<Looked, Never> {
    if let running = pending[address] { return running }
    let task = Task {
      let looked = await self.resolve(address)
      self.pending[address] = nil
      return looked
    }
    pending[address] = task
    return task
  }

  private func resolve(_ address: String) async -> Looked {
    let now = Date().epochMs
    let entry = entries[address]
    if let entry,
      now - entry.fetchedAt < (entry.key != nil ? Self.foundKeepMs : Self.missKeepMs)
    {
      known[address] = entry.key
      return Looked(key: entry.key, known: true)
    }
    switch await fetch(address) {
    case .found(let key, let source):
      save(
        address,
        CachedKey(key: key, source: source, fetchedAt: now, seenAt: entry?.seenAt ?? 0))
      return Looked(key: key, known: true)
    case .none:
      // an Autocrypt key stays until a lookup finds a newer one; a miss doesn't erase it.
      let kept = entry?.source == .autocrypt ? entry?.key : nil
      save(
        address,
        CachedKey(
          key: kept, source: entry?.source ?? .wkd, fetchedAt: now, seenAt: entry?.seenAt ?? 0))
      return Looked(key: kept, known: true)
    case .unreachable:
      known[address] = entry?.key
      return Looked(key: entry?.key, known: entry != nil)
    }
  }

  /// look up these addresses in the background, never blocking the caller (composing).
  func request(_ addresses: [String]) {
    for address in Set(addresses.map(PlainAddress.addressKey)) where address.contains("@") {
      if known.keys.contains(address) || pending[address] != nil { continue }
      Task { _ = await lookup(address) }
    }
  }

  /// keep the key an incoming message's Autocrypt header gave its sender, when that message is
  /// newer than the one that set the cached key.
  func noteAutocrypt(_ address: String, key: String, messageDate: Int64) {
    let wanted = PlainAddress.addressKey(address)
    if let entry = entries[wanted], entry.seenAt >= messageDate { return }
    save(
      wanted,
      CachedKey(key: key, source: .autocrypt, fetchedAt: Date().epochMs, seenAt: messageDate))
  }

  /// forget every cached key.
  func clear() {
    entries = [:]
    known = [:]
    store.delete()
  }
}

/// resumes a continuation with the first answer given and ignores the rest.
private final class FirstAnswer<Value: Sendable>: Sendable {
  private let continuation: Mutex<CheckedContinuation<Value, Never>?>

  init(_ continuation: CheckedContinuation<Value, Never>) {
    self.continuation = Mutex(continuation)
  }

  /// resumes with `value` unless an answer came before.
  func give(_ value: Value) {
    continuation.withLock { waiting in
      waiting?.resume(returning: value)
      waiting = nil
    }
  }
}

/// looking up an address's key on the network: WKD (advanced, then direct), then
/// keys.openpgp.org, each answer through `Pgp.keyFromAnswer`.
enum KeyLookup {
  private static let maxAnswerBytes = 256 * 1024

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 5
    configuration.timeoutIntervalForResource = 5
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
  }()

  /// the key for `address`, or why there is none.
  static func fetch(_ address: String) async -> KeyAnswer {
    guard let urls = try? Pgp.wkdUrls(address) else { return .none }
    for url in [urls.advanced, urls.direct] {
      if case .found(let key, let source) = await get(url, address: address, source: .wkd) {
        return .found(key, source)
      }
    }
    // most domains have no WKD host at all, so only keys.openpgp.org's answer tells offline from
    // "none".
    return await get(Pgp.vksUrl(address), address: address, source: .vks)
  }

  private static func get(_ link: String, address: String, source: KeySource) async -> KeyAnswer {
    guard let url = URL(string: link) else { return .none }
    do {
      let (bytes, response) = try await session.bytes(from: url)
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      if status == 404 {
        return .none
      } else if status != 200 {
        return .unreachable
      }
      var data: [UInt8] = []
      for try await byte in bytes {
        data.append(byte)
        if data.count > maxAnswerBytes { return .none }
      }
      return Pgp.keyFromAnswer(data, address: address).map { .found($0, source) } ?? .none
    } catch {
      return .unreachable
    }
  }
}
