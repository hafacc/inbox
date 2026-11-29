import Foundation
import Testing

@testable import InboxCore

@Suite struct OfflineQueueFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("offline-queue-fixtures.json")
  }

  // a fixture change without its id, given one from its seq as web's spec does.
  private struct FixtureChange: Decodable, Hashable {
    let seq: Int
    let threadId: String
    let add: [String]
    let remove: [String]
  }

  private func withIds(_ value: JSONValue?) throws -> [LabelChange] {
    try (value ?? .array([])).decode([FixtureChange].self).map { change in
      LabelChange(
        id: "c\(change.seq)", seq: change.seq, threadId: change.threadId, add: change.add,
        remove: change.remove)
    }
  }

  private func withoutIds(_ changes: [LabelChange]) -> [FixtureChange] {
    changes.map { change in
      FixtureChange(
        seq: change.seq, threadId: change.threadId, add: change.add, remove: change.remove)
    }
  }

  private func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
  }

  @Test func enqueue() throws {
    for testCase in try fixtureCases(cases, "enqueue") {
      let added = try #require(testCase["add"]).decode([NewLabelChange].self)
      let queue = OfflineQueue.enqueueAll(try withIds(testCase["queue"]), added)
      #expect(
        queue.map(\.seq) == (testCase["seqs"]?.arrayValue ?? []).compactMap(\.intValue),
        caseName(testCase))
    }
  }

  @Test func applyChange() throws {
    for testCase in try fixtureCases(cases, "applyChange") {
      let labels = OfflineQueue.applyChange(
        strings(testCase["labels"]), add: strings(testCase["add"]),
        remove: strings(testCase["remove"]))
      #expect(labels == strings(testCase["expect"]), caseName(testCase))
    }
  }

  @Test func compact() throws {
    for testCase in try fixtureCases(cases, "compact") {
      let compacted = OfflineQueue.compact(try withIds(testCase["queue"]))
      #expect(
        withoutIds(compacted) == (try #require(testCase["expect"]).decode([FixtureChange].self)),
        caseName(testCase))
    }
  }

  // what a replay fixture's sender saw and did.
  private actor ReplayLog {
    var queue: [LabelChange]
    var sent: [String] = []
    var queuedFor: Set<String> = []
    let later: [String]
    let meanwhile: [String: [NewLabelChange]]

    init(queue: [LabelChange], later: [String], meanwhile: [String: [NewLabelChange]]) {
      self.queue = queue
      self.later = later
      self.meanwhile = meanwhile
    }

    func send(_ change: LabelChange) -> ReplayAnswer {
      sent.append(change.threadId)
      if let queued = meanwhile[change.threadId], !queuedFor.contains(change.threadId) {
        queuedFor.insert(change.threadId)
        queue = OfflineQueue.enqueueAll(queue, queued)
      }
      if later.contains(change.threadId) {
        return .later
      } else {
        queue = queue.filter { entry in
          entry.threadId != change.threadId || entry.seq > change.seq
        }
        return .settled
      }
    }
  }

  @Test func replay() async throws {
    for testCase in try fixtureCases(cases, "replay") {
      let log = ReplayLog(
        queue: try withIds(testCase["queue"]), later: strings(testCase["later"]),
        meanwhile: try (testCase["queuedWhileSending"] ?? .object([:])).decode(
          [String: [NewLabelChange]].self))
      let drained = await OfflineQueue.replay(
        queue: { await log.queue }, send: { change in await log.send(change) })
      #expect(await log.sent == strings(testCase["sent"]), caseName(testCase))
      #expect(drained == testCase["drained"]?.boolValue, caseName(testCase))
      #expect(
        await log.queue.map(\.seq) == (testCase["left"]?.arrayValue ?? []).compactMap(\.intValue),
        caseName(testCase))
    }
  }

  @Test func ownIds() {
    let first = OfflineQueue.enqueueAll([], [NewLabelChange(threadId: "a", add: [], remove: [])])
    let second = OfflineQueue.enqueueAll([], [NewLabelChange(threadId: "b", add: [], remove: [])])
    #expect(first[0].seq == second[0].seq)
    #expect(first[0].id != second[0].id)
  }

  @Test func tiesGoById() {
    let queue = [
      LabelChange(id: "tab2", seq: 1, threadId: "b", add: [], remove: ["INBOX"]),
      LabelChange(id: "tab1", seq: 1, threadId: "a", add: [], remove: ["INBOX"]),
    ]
    #expect(OfflineQueue.inReplayOrder(queue).map(\.id) == ["tab1", "tab2"])
    #expect(OfflineQueue.compact(queue).map(\.id) == ["tab1", "tab2"])
  }

  private actor Concurrency {
    var running = 0
    var most = 0
    var left: [LabelChange]

    init(_ left: [LabelChange]) { self.left = left }

    func start() {
      running += 1
      most = max(most, running)
    }

    func finish(_ change: LabelChange) {
      running -= 1
      left = left.filter { entry in entry.threadId != change.threadId }
    }
  }

  @Test func sendsUpToLimit() async {
    let state = Concurrency([
      LabelChange(id: "c1", seq: 1, threadId: "a", add: [], remove: []),
      LabelChange(id: "c2", seq: 2, threadId: "b", add: [], remove: []),
    ])
    _ = await OfflineQueue.replay(
      queue: { await state.left },
      send: { change in
        await state.start()
        try? await Task.sleep(for: .milliseconds(20))
        await state.finish(change)
        return .settled
      }, limit: 2)
    #expect(await state.most == 2)
  }
}
