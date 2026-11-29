import Foundation
import InboxCore
import Testing

@testable import Inbox

/// how long a send waits for recipients' keys (`KeyDirectory.keyWithin`): fresh cache at once,
/// the cache when offline or slow, unknown when nothing can tell, as web's key-cache tests.
@MainActor
@Suite struct KeyDirectoryTests {
  private let address = "sam@example.com"

  // counts the lookups a directory makes.
  private final class Lookups {
    var count = 0
  }

  // a clock whose every wait is already over, so a send's wait ends before any lookup that
  // hasn't answered yet, however fast or slow the machine.
  private struct ElapsedClock: Clock {
    var now: ContinuousClock.Instant { .now }
    var minimumResolution: Duration { .zero }
    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {}
  }

  private func directory(
    cached: CachedKey? = nil, lookups: Lookups = Lookups(),
    clock: any Clock<Duration> = ContinuousClock(),
    answer: @escaping @MainActor () async -> KeyAnswer
  ) -> KeyDirectory {
    let store = MemoryKeyCache()
    if let cached { store.save([address: cached]) }
    return KeyDirectory(store: store, clock: clock) { _ in
      lookups.count += 1
      return await answer()
    }
  }

  private func entry(_ key: String?, daysOld: Int) -> CachedKey {
    CachedKey(
      key: key, source: .wkd,
      fetchedAt: Date().addingTimeInterval(-Double(daysOld) * 86_400).epochMs, seenAt: 0)
  }

  @Test func aFreshCachedKeyComesAtOnce() async {
    let lookups = Lookups()
    let keys = directory(cached: entry("fresh", daysOld: 0), lookups: lookups) { .none }
    #expect(await keys.keyWithin(address) == .found("fresh"))
    #expect(lookups.count == 0)
  }

  @Test func offlineWithNothingCachedIsUnknown() async {
    let keys = directory { .unreachable }
    #expect(await keys.keyWithin(address) == .unknown)
  }

  @Test func offlineWithAStaleEntryUsesItsKey() async {
    let keys = directory(cached: entry("stale", daysOld: 30)) { .unreachable }
    #expect(await keys.keyWithin(address) == .found("stale"))
  }

  @Test func aSlowLookupIsUnknownAfterTheWaitAndStillFillsTheCache() async {
    // the lookup answers only once the wait has given up on it.
    let (answered, answer) = AsyncStream<Void>.makeStream()
    let keys = directory(clock: ElapsedClock()) {
      for await _ in answered {}
      return .found("late", .wkd)
    }
    #expect(await keys.keyWithin(address) == .unknown)
    answer.finish()
    #expect(await keys.lookup(address) == "late")
    #expect(keys.cached(address) == "late")
  }

  @Test func aConfirmedMissIsNoKey() async {
    let keys = directory { .none }
    #expect(await keys.keyWithin(address) == .none)
  }
}
