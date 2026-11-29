import Foundation
import Testing

@testable import InboxCore

// the Gmail calls the inbox and its bundles make, played against a fake mailbox the way the apps
// make them (`shared/src/bundle-fetch.spec.ts`): the inbox's pages of 25 load until the screen
// holds a dozen rows, each bundle label they show (or the device remembers) fetches its own first
// page before the next inbox page, inbox pages leave out bundles whose list came back, and once
// they leave any out the inbox's pinned threads come from their own list.

private let inboxPage = 25
private let screenRows = 12
private let minGroup = 3

private let knownLabels = [
  QueryLabel(id: "CATEGORY_PROMOTIONS", name: "Promotions"),
  QueryLabel(id: "Label_gh", name: "GitHub"),
]

// a GitHub thread pinned far below the bundle's first ten.
private let deepPinned = "t282"

private struct FakeThread {
  let id: String
  let labels: [String]
}

// 300 inbox threads, newest first: most promotions, some GitHub (or none), a few plain.
private func mailbox(github: Bool = true) -> [FakeThread] {
  (0..<300).map { index in
    let slot = index % 20
    var labels =
      slot < 2
      ? ["INBOX"]
      : slot == 2 && github ? ["INBOX", "Label_gh"] : ["INBOX", "CATEGORY_PROMOTIONS"]
    let id = "t\(index)"
    if id == deepPinned && github { labels.append(Bundles.pinnedLabel) }
    return FakeThread(id: id, labels: labels)
  }
}

private struct ListCall {
  let labelIds: [String]
  let query: String
  let max: Int
  let token: String?
}

private struct ListPage {
  let ids: [String]
  let next: String?
}

private struct GmailUnavailable: Error {}

private final class FakeGmail {
  var lists = 0
  var reads = 0
  // labels whose own list Gmail fails.
  var failing = Set<String>()
  private let threads: [FakeThread]
  private let labelsById: [String: [String]]

  init(_ threads: [FakeThread]) {
    self.threads = threads
    labelsById = Dictionary(
      uniqueKeysWithValues: threads.map { thread in (thread.id, thread.labels) })
  }

  func list(_ call: ListCall) throws -> ListPage {
    lists += 1
    if call.labelIds.contains(where: { label in failing.contains(label) }) {
      throw GmailUnavailable()
    }
    let left = call.query.split(separator: " ").map(String.init)
    let matching = threads.filter { thread in
      call.labelIds.allSatisfy { label in thread.labels.contains(label) }
        && !left.contains { term in
          thread.labels.contains { label in
            Bundles.inboxExclusion(knownLabels.filter { entry in entry.id == label })
              .split(separator: " ").map(String.init).contains(term)
          }
        }
    }
    var start = 0
    if let token = call.token {
      let parts = token.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
      #expect(parts[0] == call.query)
      start = Int(parts[1]) ?? 0
    }
    let end = start + call.max
    return ListPage(
      ids: matching[min(start, matching.count)..<min(end, matching.count)].map(\.id),
      next: end < matching.count ? "\(call.query)|\(end)" : nil)
  }

  func labelsOf(_ id: String) -> [String] {
    labelsById[id] ?? []
  }
}

private struct BundleState {
  let ids: [String]
  let next: String?
  let paged: Bool
}

private final class FetchClient {
  let gmail: FakeGmail
  var summaries = Set<String>()
  var inbox: [String] = []
  var inboxNext: String? = nil
  var tokenQuery = ""
  var pinned: [String] = []
  var pinnedFresh = false
  // bundle lists asked for this session; only those that came back leave the inbox.
  var requested = Set<String>()
  var bundles: [String: BundleState] = [:]
  var stale = Set<String>()
  private let remembered: Set<String>

  init(_ gmail: FakeGmail, cached: [String] = [], remembered: [String] = []) {
    self.gmail = gmail
    summaries = Set(cached)
    self.remembered = Set(remembered)
  }

  // bundles in the order they were first fetched, as a JavaScript `Map` iterates.
  private var bundleOrder: [String] = []

  private func bundleLists() -> [BundleList] {
    bundleOrder.compactMap { labelId in
      bundles[labelId].map { bundle in
        BundleList(labelId: labelId, ids: bundle.ids, more: bundle.next != nil)
      }
    }
  }

  // what the device keeps for the next session.
  func remember() -> [String] {
    Bundles.bundlesToRemember(bundleLists())
  }

  private func read(_ ids: [String]) {
    for id in ids where summaries.insert(id).inserted {
      gmail.reads += 1
    }
  }

  private func fetchDueBundles() {
    let labels = inbox.map { id in gmail.labelsOf(id) }
    let due = Bundles.bundlesToFetch(
      knownLabels.map(\.id), inboxLabels: labels, fetched: requested, remembered: remembered)
    for labelId in due {
      requested.insert(labelId)
      loadBundle(labelId)
    }
  }

  func exclusion() -> String {
    Bundles.inboxExclusion(
      knownLabels.filter { label in bundles[label.id] != nil }, known: knownLabels)
  }

  // a bundle's first page (a paged one keeps its later pages), or with `more` its next page.
  @discardableResult
  func loadBundle(_ labelId: String, more: Bool = false) -> Bool {
    let current = bundles[labelId]
    let page: ListPage
    do {
      page = try gmail.list(
        ListCall(
          labelIds: ["INBOX", labelId], query: "",
          max: more ? Bundles.pageSize : Bundles.firstPage, token: more ? current?.next : nil))
    } catch {
      stale.insert(labelId)
      return false
    }
    stale.remove(labelId)
    read(page.ids)
    let merged =
      !more && current?.paged == true && page.next != nil
      ? Bundles.mergeFirstPage(existing: current?.ids ?? [], page: page.ids) : nil
    if bundles[labelId] == nil { bundleOrder.append(labelId) }
    bundles[labelId] = BundleState(
      ids: more ? (current?.ids ?? []) + page.ids : (merged ?? page.ids),
      next: merged != nil ? current?.next : page.next,
      paged: more || merged != nil)
    return true
  }

  func loadInbox(more: Bool = false) throws {
    fetchDueBundles()
    let query = exclusion()
    let request =
      more
      ? Bundles.inboxNextPage(query, pageToken: inboxNext, tokenQuery: tokenQuery)
      : InboxPageRequest(query: query, pageToken: nil)
    if !more { pinnedFresh = false }
    if !query.isEmpty && !pinnedFresh {
      pinned = try gmail.list(
        ListCall(
          labelIds: ["INBOX", Bundles.pinnedLabel], query: "", max: Bundles.pinnedPage, token: nil)
      ).ids
      read(pinned)
      pinnedFresh = true
    }
    let page = try gmail.list(
      ListCall(labelIds: ["INBOX"], query: request.query, max: inboxPage, token: request.pageToken))
    read(page.ids)
    if more {
      var seen = Set(inbox)
      inbox += page.ids.filter { id in seen.insert(id).inserted }
    } else {
      inbox = page.ids
    }
    inboxNext = page.next
    tokenQuery = request.query
    fetchDueBundles()
  }

  // a refresh after history touched bundles: their first page again, failed ones retried.
  func refresh(_ touched: [String]) throws {
    stale.formUnion(touched)
    try loadInbox()
    for labelId in knownLabels.map(\.id) where stale.contains(labelId) {
      loadBundle(labelId)
    }
  }

  func ids() -> [String] {
    Bundles.inboxThreadIds(
      inbox,
      bundles: bundleLists() + [BundleList(labelId: Bundles.pinnedLabel, ids: pinned, more: false)],
      labelsOf: { id in self.gmail.labelsOf(id) })
  }

  func rows() -> Int {
    var perLabel: [String: Int] = [:]
    var singles = 0
    for id in ids() {
      let labels = gmail.labelsOf(id)
      let label = labels.first { entry in knownLabels.contains { known in known.id == entry } }
      if let label, !labels.contains(Bundles.pinnedLabel) {
        perLabel[label, default: 0] += 1
      } else {
        singles += 1
      }
    }
    return singles
      + perLabel.values.reduce(0) { total, count in total + (count >= minGroup ? 1 : count) }
  }

  // the list's end stays in view, so pages load until the screen is full.
  func fillScreen() throws {
    try loadInbox()
    while rows() < screenRows && inboxNext != nil {
      try loadInbox(more: true)
    }
  }

  // a bundle opened: its next page, once.
  func open(_ labelId: String) {
    if let bundle = bundles[labelId], !bundle.paged, bundle.next != nil {
      loadBundle(labelId, more: true)
    }
  }

  // done all on a bundle Gmail has more of: every unpinned inbox thread with its label, by id.
  func doneAllIds(_ labelId: String) throws -> [String] {
    func every(_ labelIds: [String]) throws -> [String] {
      var ids: [String] = []
      var token: String? = nil
      repeat {
        let page = try gmail.list(ListCall(labelIds: labelIds, query: "", max: 500, token: token))
        ids += page.ids
        token = page.next
      } while token != nil
      return ids
    }
    let pinned = Set(try every(["INBOX", labelId, Bundles.pinnedLabel]))
    return try every(["INBOX", labelId]).filter { id in !pinned.contains(id) }
  }
}

private func held(_ client: FetchClient, _ labelId: String) -> Int {
  Set(
    client.inbox.filter { id in client.gmail.labelsOf(id).contains(labelId) }
      + (client.bundles[labelId]?.ids ?? [])
  ).count
}

@Suite struct BundleFetchTests {
  @Test func aColdLoadListsTheInboxTwiceEachBundleAndThePinnedThreads() throws {
    let gmail = FakeGmail(mailbox())
    let client = FetchClient(gmail)
    try client.fillScreen()
    // inbox page one, a list per bundle, the pinned list, then the inbox again without bundles.
    #expect(gmail.lists == 5)
    #expect(gmail.reads == 55)
    #expect(held(client, "CATEGORY_PROMOTIONS") == 19)
    #expect(held(client, "Label_gh") == 10)
    #expect(client.ids().contains(deepPinned))
  }

  @Test func aWarmLoadLeavesRememberedBundlesOutAndReadsNothingItHas() throws {
    let threads = mailbox()
    let first = FetchClient(FakeGmail(threads))
    try first.fillScreen()
    #expect(first.remember() == ["CATEGORY_PROMOTIONS", "Label_gh"])
    let gmail = FakeGmail(threads)
    let client = FetchClient(gmail, cached: threads.map(\.id), remembered: first.remember())
    try client.fillScreen()
    // a list per remembered bundle, the pinned list, then the inbox once, already without them.
    #expect(gmail.lists == 4)
    #expect(gmail.reads == 0)
    #expect(held(client, "CATEGORY_PROMOTIONS") == 10)
    #expect(held(client, "Label_gh") == 10)
    #expect(client.ids().contains(deepPinned))
  }

  @Test func aRememberedLabelWithNoInboxMailCostsOneEmptyListThenIsForgotten() throws {
    let threads = mailbox(github: false)
    let gmail = FakeGmail(threads)
    let client = FetchClient(
      gmail, cached: threads.map(\.id), remembered: ["CATEGORY_PROMOTIONS", "Label_gh"])
    try client.fillScreen()
    #expect(gmail.lists == 4)
    #expect(client.bundles["Label_gh"]?.ids == [])
    #expect(client.remember() == ["CATEGORY_PROMOTIONS"])
  }

  @Test func openingABundleListsItsNextFiftyOnceShowMoreFiftyMore() throws {
    let gmail = FakeGmail(mailbox())
    let client = FetchClient(gmail)
    try client.fillScreen()
    let lists = gmail.lists
    let reads = gmail.reads
    client.open("CATEGORY_PROMOTIONS")
    client.open("CATEGORY_PROMOTIONS")
    #expect(gmail.lists - lists == 1)
    #expect(gmail.reads - reads <= Bundles.pageSize)
    #expect(client.bundles["CATEGORY_PROMOTIONS"]?.ids.count == 60)
    client.loadBundle("CATEGORY_PROMOTIONS", more: true)
    #expect(gmail.lists - lists == 2)
    #expect(client.bundles["CATEGORY_PROMOTIONS"]?.ids.count == 110)
  }

  @Test func aFailedBundleListLeavesItsThreadsInTheInboxUntilARefresh() throws {
    let gmail = FakeGmail(mailbox())
    gmail.failing.insert("Label_gh")
    let client = FetchClient(gmail)
    try client.fillScreen()
    #expect(client.exclusion() == "-category:promotions")
    #expect(client.stale == ["Label_gh"])
    #expect(held(client, "Label_gh") > 0)
    gmail.failing.removeAll()
    let lists = gmail.lists
    try client.refresh([])
    // the inbox's first page, the pinned list, and the bundle that failed.
    #expect(gmail.lists - lists == 3)
    #expect(client.stale.isEmpty)
    #expect(client.exclusion() == "-category:promotions -label:github")
  }

  @Test func aRefreshOfAnOpenedBundleListsItsFirstTenAndKeepsThePagesPastThem() throws {
    let gmail = FakeGmail(mailbox())
    let client = FetchClient(gmail)
    try client.fillScreen()
    client.open("CATEGORY_PROMOTIONS")
    let lists = gmail.lists
    let reads = gmail.reads
    try client.refresh(["CATEGORY_PROMOTIONS"])
    #expect(gmail.lists - lists == 3)
    #expect(gmail.reads - reads == 0)
    #expect(client.bundles["CATEGORY_PROMOTIONS"]?.ids.count == 60)
  }

  @Test func doneAllOnABundleGmailHasMoreOfListsItsIdsWithoutReadingAThread() throws {
    let gmail = FakeGmail(mailbox())
    let client = FetchClient(gmail)
    try client.fillScreen()
    let lists = gmail.lists
    let reads = gmail.reads
    let ids = try client.doneAllIds("Label_gh")
    #expect(gmail.lists - lists == 2)
    #expect(gmail.reads - reads == 0)
    #expect(ids.count == 14)
    #expect(!ids.contains(deepPinned))
  }
}
