import Foundation
import Testing

@testable import InboxCore

@Suite struct BundleFixtureTests {
  let cases: JSONValue

  init() throws {
    cases = try fixture("bundle-fixtures.json")
  }

  private func section(_ name: String) throws -> [JSONValue] {
    let list = try #require(cases[name]?.arrayValue, "missing \(name)")
    #expect(!list.isEmpty, "empty \(name)")
    return list
  }

  private func strings(_ value: JSONValue?) throws -> [String] {
    try (value ?? .array([])).decode([String].self)
  }

  // a history record as the fixtures write it; their messages carry no thread id.
  private func record(_ raw: JSONValue) -> HistoryRecord {
    func message(_ entry: JSONValue) -> HistoryMessage {
      HistoryMessage(
        id: entry["message"]?["id"]?.stringValue ?? "", threadId: "",
        labelIds: entry["message"]?["labelIds"]?.arrayValue?.compactMap(\.stringValue))
    }
    func messages(_ key: String) -> [HistoryMessageChange]? {
      raw[key]?.arrayValue?.map { entry in HistoryMessageChange(message: message(entry)) }
    }
    func labels(_ key: String) -> [HistoryLabelChange]? {
      raw[key]?.arrayValue?.map { entry in
        HistoryLabelChange(
          message: message(entry),
          labelIds: entry["labelIds"]?.arrayValue?.compactMap(\.stringValue))
      }
    }
    return HistoryRecord(
      messagesAdded: messages("messagesAdded"), messagesDeleted: messages("messagesDeleted"),
      labelsAdded: labels("labelsAdded"), labelsRemoved: labels("labelsRemoved"))
  }

  @Test func inboxThreadIds() throws {
    for testCase in try section("ids") {
      let labels = try #require(testCase["labels"]).decode([String: [String]].self)
      let got = Bundles.inboxThreadIds(
        try strings(testCase["inboxIds"]),
        bundles: try #require(testCase["bundles"]).decode([BundleList].self),
        labelsOf: { id in labels[id] })
      #expect(got == (try strings(testCase["expect"])), caseName(testCase))
    }
  }

  @Test func bundlesToFetch() throws {
    for testCase in try section("fetch") {
      let got = Bundles.bundlesToFetch(
        try strings(testCase["bundleLabels"]),
        inboxLabels: try #require(testCase["inboxLabels"]).decode([[String]].self),
        fetched: Set(try strings(testCase["fetched"])),
        remembered: Set(try strings(testCase["remembered"])))
      #expect(got == (try strings(testCase["expect"])), caseName(testCase))
    }
  }

  @Test func inInbox() throws {
    for testCase in try section("inbox") {
      #expect(
        Bundles.inInbox(try strings(testCase["labels"])) == testCase["expect"]?.boolValue,
        caseName(testCase))
    }
  }

  @Test func bundlesToTopUp() throws {
    for testCase in try section("topUp") {
      let bundles = try #require(testCase["bundles"]).decode([BundleSupply].self)
      #expect(
        Bundles.bundlesToTopUp(bundles) == (try strings(testCase["expect"])), caseName(testCase))
    }
  }

  @Test func bundleSweepIds() throws {
    for testCase in try section("sweep") {
      let got = Bundles.bundleSweepIds(
        shown: try #require(testCase["shown"]).decode([SweptThread].self),
        listed: try strings(testCase["listed"]), pinned: try strings(testCase["pinned"]))
      #expect(got == (try strings(testCase["expect"])), caseName(testCase))
    }
  }

  @Test func bundleUnpinsAll() throws {
    for testCase in try section("unpinAll") {
      let got = Bundles.bundleUnpinsAll(
        shown: try #require(testCase["shown"]).decode([SweptThread].self),
        todosPinned: try #require(testCase["todosPinned"]).decode([Bool].self),
        more: try #require(testCase["more"]?.boolValue as Bool?))
      #expect(got == testCase["expect"]?.boolValue, caseName(testCase))
    }
  }

  @Test func bundlesToRemember() throws {
    for testCase in try section("remember") {
      let bundles = try #require(testCase["bundles"]).decode([BundleList].self)
      #expect(
        Bundles.bundlesToRemember(bundles) == (try strings(testCase["expect"])),
        caseName(testCase))
    }
  }

  @Test func bundleLine() throws {
    for testCase in try section("line") {
      let items = try #require(testCase["items"]?.arrayValue).map { item in
        BundleLineItem(
          text: try #require(item["text"]?.stringValue), todo: item["kind"]?.stringValue == "todo")
      }
      let expected = try #require(testCase["expect"]?.arrayValue).map { name in
        try plainPieces(name)
      }
      #expect(Bundles.bundleLine(items) == expected, caseName(testCase))
    }
  }

  @Test func bundleCounts() throws {
    for testCase in try section("counts") {
      let got = Bundles.bundleCounts(
        threads: try #require(testCase["threads"]?.intValue),
        unread: try #require(testCase["unread"]?.intValue),
        more: try #require(testCase["more"]?.boolValue as Bool?),
        todos: testCase["todos"]?.intValue ?? 0)
      #expect(
        got == (try #require(testCase["expect"]).decode(BundleCounts.self)), caseName(testCase))
    }
  }

  @Test func inboxExclusion() throws {
    for testCase in try section("exclusion") {
      let got = Bundles.inboxExclusion(
        try #require(testCase["labels"]).decode([QueryLabel].self),
        known: try testCase["known"]?.decode([QueryLabel].self))
      #expect(got == testCase["expect"]?.stringValue, caseName(testCase))
    }
  }

  @Test func mergeFirstPage() throws {
    for testCase in try section("merge") {
      let got = Bundles.mergeFirstPage(
        existing: try strings(testCase["existing"]), page: try strings(testCase["page"]))
      let expected = try #require(testCase["expect"])
      #expect(
        got == (expected.isNull ? nil : try expected.decode([String].self)), caseName(testCase))
    }
  }

  @Test func inboxNextPage() throws {
    for testCase in try section("nextPage") {
      let got = Bundles.inboxNextPage(
        try #require(testCase["query"]?.stringValue),
        pageToken: testCase["pageToken"]?.stringValue,
        tokenQuery: try #require(testCase["tokenQuery"]?.stringValue))
      #expect(
        got == (try #require(testCase["expect"]).decode(InboxPageRequest.self)),
        caseName(testCase))
    }
  }

  @Test func touchedBundles() throws {
    for testCase in try section("touched") {
      let records = (testCase["records"]?.arrayValue ?? []).map(record)
      let got = Bundles.touchedBundles(
        records, bundleLabelIds: try strings(testCase["bundleLabels"]))
      #expect(got == (try strings(testCase["expect"])), caseName(testCase))
    }
  }
}
