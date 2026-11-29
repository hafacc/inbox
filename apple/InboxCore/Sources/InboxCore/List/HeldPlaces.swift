// places an open thread or bundle keeps in the list until it closes, so acting on it doesn't move
// it under the user. A list sorts and sections a held thread or bundle by its held place instead
// of its live one; once it closes it lets go. The thread or todo the keyboard focused holds only
// its pinning; one focused by a click or tap holds nothing (`HeldPlaces.pinHeldFocus`). Ported
// from shared/src/held-places.ts; runs shared/testdata/held-place-fixtures.json.

/// where an open thread sat when it opened.
public struct ThreadPlace: Sendable, Hashable, Codable {
  /// the date it sorted by, epoch milliseconds.
  public let date: Int64
  /// whether it sat with the pinned threads.
  public let pinned: Bool
  /// whether it sat on its own row rather than in a bundle.
  public let single: Bool

  /// a thread place.
  public init(date: Int64, pinned: Bool, single: Bool) {
    self.date = date
    self.pinned = pinned
    self.single = single
  }
}

/// places held for open threads and bundles.
public struct HeldPlaces: Sendable, Hashable {
  /// open threads, by thread id.
  public let threads: [String: ThreadPlace]
  /// open bundles by label id: the date of their newest thread when they opened, epoch ms.
  public let bundles: [String: Int64]
  /// focused threads not open, by thread id, and focused todos, by row key: whether they were
  /// pinned when focus came to them.
  public let pins: [String: Bool]

  /// no places held.
  public static let none = HeldPlaces()

  /// held places.
  public init(
    threads: [String: ThreadPlace] = [:], bundles: [String: Int64] = [:],
    pins: [String: Bool] = [:]
  ) {
    self.threads = threads
    self.bundles = bundles
    self.pins = pins
  }

  /// the focused row whose pinning holds: the focused row if the keyboard focused it.
  public static func pinHeldFocus(_ focus: String?, focusBy: FocusSource?) -> String? {
    focusBy == .keyboard ? focus : nil
  }

  /// the places to hold while `open` is open, each open thread and bundle at the place the list
  /// shows it.
  ///
  /// one held before keeps its held place, one newly open holds the place it shows at, and one no
  /// longer open lets go, unless `release` is false (while its close still plays). A focused
  /// thread's pinning is held the same way, but lets go as soon as focus leaves. Equal to `self`
  /// when nothing changed.
  public func holding(_ open: HeldPlaces, release: Bool = true) -> HeldPlaces {
    HeldPlaces(
      threads: Self.holdEach(threads, open.threads, release: release),
      bundles: Self.holdEach(bundles, open.bundles, release: release),
      pins: Self.holdEach(pins, open.pins, release: true))
  }

  private static func holdEach<Place>(
    _ held: [String: Place], _ open: [String: Place], release: Bool
  ) -> [String: Place] {
    var next = held.filter { key, _ in !release || open[key] != nil }
    for (key, place) in open where next[key] == nil {
      next[key] = place
    }
    return next
  }
}
