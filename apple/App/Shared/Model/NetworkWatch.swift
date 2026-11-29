import Foundation
import Network

/// whether the device has a network, and whether it is one that isn't metered (not cellular, a
/// personal hotspot or Low Data Mode), as the system's path monitor says.
@MainActor
final class NetworkWatch {
  /// the app's one watch.
  static let shared = NetworkWatch()

  /// whether the device has a usable network.
  private(set) var online = true
  /// whether that network isn't metered, so the saved copy's first fill may run on it.
  private(set) var unmetered = false

  private let monitor = NWPathMonitor()
  private var handlers: [UUID: @MainActor (NetworkWatch) -> Void] = [:]

  private init() {
    monitor.pathUpdateHandler = { [weak self] path in
      let online = path.status == .satisfied
      let unmetered = online && !path.isExpensive && !path.isConstrained
      Task { @MainActor [weak self] in self?.apply(online: online, unmetered: unmetered) }
    }
    monitor.start(queue: DispatchQueue(label: "cc.hafa.inbox.network"))
  }

  private func apply(online: Bool, unmetered: Bool) {
    guard online != self.online || unmetered != self.unmetered else { return }
    self.online = online
    self.unmetered = unmetered
    for handler in handlers.values { handler(self) }
  }

  /// call `handler` each time the network changes; returns the key `stopObserving` takes.
  func observe(_ handler: @escaping @MainActor (NetworkWatch) -> Void) -> UUID {
    let key = UUID()
    handlers[key] = handler
    return key
  }

  /// stop calling the handler `observe` returned `key` for.
  func stopObserving(_ key: UUID) {
    handlers[key] = nil
  }
}
