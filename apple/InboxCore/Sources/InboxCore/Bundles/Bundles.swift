import Foundation

/// one bundle label's own inbox list (`threads.list` of INBOX and the label).
public struct BundleList: Sendable, Hashable, Codable {
  /// the label.
  public let labelId: String
  /// thread ids fetched so far, newest first.
  public let ids: [String]
  /// whether Gmail has a next page.
  public let more: Bool

  /// makes a list from its label, ids and whether Gmail has more.
  public init(labelId: String, ids: [String], more: Bool) {
    self.labelId = labelId
    self.ids = ids
    self.more = more
  }
}

/// a label as the inbox's own query names it.
public struct QueryLabel: Sendable, Hashable, Codable {
  /// label id.
  public let id: String
  /// label name.
  public let name: String

  /// makes a label from its id and name.
  public init(id: String, name: String) {
    self.id = id
    self.name = name
  }
}

/// the query and page token of the inbox's next page.
public struct InboxPageRequest: Sendable, Hashable, Codable {
  /// gmail query, "" for none.
  public let query: String
  /// page token, nil to start from the newest.
  public let pageToken: String?

  private enum CodingKeys: String, CodingKey {
    case query = "q"
    case pageToken
  }

  /// makes a request from its query and page token.
  public init(query: String, pageToken: String?) {
    self.query = query
    self.pageToken = pageToken
  }
}

/// what a bundle row counts.
public struct BundleCounts: Sendable, Hashable, Codable {
  /// threads and todos, as "12" or "50+".
  public let threads: String
  /// unread threads, as "3 new" or "50+ new"; nil when none.
  public let unread: String?

  /// makes counts from their texts.
  public init(threads: String, unread: String?) {
    self.threads = threads
    self.unread = unread
  }
}

/// a loaded thread of a bundle, as Done all and a bundle's swipe see it.
public struct SweptThread: Sendable, Hashable, Codable {
  /// its id.
  public let id: String
  /// whether it is pinned.
  public let pinned: Bool

  /// makes a thread from its id and pinning.
  public init(id: String, pinned: Bool) {
    self.id = id
    self.pinned = pinned
  }
}

/// a bundle as `Bundles.bundlesToTopUp` weighs it.
public struct BundleSupply: Sendable, Hashable, Codable {
  /// the label.
  public let labelId: String
  /// its threads the inbox shows now.
  public let shown: Int
  /// whether Gmail has a next page.
  public let more: Bool
  /// whether a page is being fetched.
  public let loading: Bool
  /// whether its last page failed to load.
  public let failed: Bool
  /// whether it is open.
  public let open: Bool
  /// whether the end of its open list is on screen.
  public let endShown: Bool
  /// how many of its loaded threads follow the one open in it; nil with none of them open.
  public let afterOpen: Int?

  /// makes a supply from its state.
  public init(
    labelId: String, shown: Int, more: Bool, loading: Bool, failed: Bool, open: Bool,
    endShown: Bool, afterOpen: Int?
  ) {
    self.labelId = labelId
    self.shown = shown
    self.more = more
    self.loading = loading
    self.failed = failed
    self.open = open
    self.endShown = endShown
    self.afterOpen = afterOpen
  }
}

/// inbox bundles' own Gmail lists, paging, counts and sweeps (`shared/src/bundles.ts`).
public enum Bundles {
  /// threads a bundle's own inbox list asks Gmail for up front.
  public static let firstPage = 10
  /// threads each later page of a bundle's own inbox list asks Gmail for.
  public static let pageSize = 50
  /// threads the inbox's pinned list (`threads.list` of INBOX and STARRED) asks Gmail for.
  public static let pinnedPage = 100
  /// the label the apps pin a thread with.
  public static let pinnedLabel = ArrivalBundles.pinnedLabel
  /// how many subjects and todo texts a closed bundle row's line names.
  public static let lineItems = 3
  /// fewest loaded threads past the one open in a bundle before its next page is fetched.
  public static let pagerAhead = 3
  /// fewest inbox threads of a label, pinned ones aside, before they fold into one bundle.
  public static let minBundleSize = 2

  /// returns the thread ids the inbox makes rows from.
  ///
  /// the inbox's own list, then each bundle list's threads that still carry its label, each id
  /// once. The pinned list joins as one more list with label `pinnedLabel`.
  public static func inboxThreadIds(
    _ inboxIds: [String], bundles: [BundleList], labelsOf: (String) -> [String]?
  ) -> [String] {
    var ids = uniqued(inboxIds)
    var seen = Set(ids)
    for bundle in bundles {
      for id in bundle.ids where labelsOf(id)?.contains(bundle.labelId) == true {
        if seen.insert(id).inserted { ids.append(id) }
      }
    }
    return ids
  }

  /// returns the Gmail query that leaves out of the inbox's own list the threads of these bundles,
  /// "" when there are none.
  ///
  /// a category with `category:`, any other label with `label:`. A label whose name holds other
  /// than letters, digits, spaces, `/` and `-`, or whose query name is shared with another of the
  /// `known` labels, isn't left out.
  public static func inboxExclusion(_ labels: [QueryLabel], known: [QueryLabel]? = nil) -> String {
    let known = known ?? labels
    return labels.flatMap { label -> [String] in
      if let category = categoryName(label.id) {
        let name = category.lowercased()
        return ["-category:\(name == "personal" ? "primary" : name)"]
      } else {
        let value = Search.labelQueryValue(label.name)
        let shared = known.contains { other in
          other.id != label.id && Search.labelQueryValue(other.name) == value
        }
        return isQuerySafe(label.name) && !shared ? ["-label:\(value)"] : []
      }
    }
    .joined(separator: " ")
  }

  /// returns the inbox's next page: a page token belongs to the query it came from, so when the
  /// query changed since, paging starts over.
  public static func inboxNextPage(_ query: String, pageToken: String?, tokenQuery: String)
    -> InboxPageRequest
  {
    InboxPageRequest(query: query, pageToken: query == tokenQuery ? pageToken : nil)
  }

  /// returns the bundle labels whose own list to fetch now: not fetched yet, and either carried by
  /// a thread of the inbox's own list or remembered from last session.
  public static func bundlesToFetch(
    _ bundleLabelIds: [String], inboxLabels: some Sequence<[String]>, fetched: Set<String>,
    remembered: Set<String> = []
  ) -> [String] {
    var seen = remembered
    for labels in inboxLabels {
      seen.formUnion(labels)
    }
    return bundleLabelIds.filter { id in seen.contains(id) && !fetched.contains(id) }
  }

  /// returns the bundle labels to remember for the next session: those whose list found threads.
  public static func bundlesToRemember(_ bundles: [BundleList]) -> [String] {
    bundles.filter { bundle in !bundle.ids.isEmpty }.map(\.labelId)
  }

  /// returns a bundle row's counts: its threads and todos together, and its unread threads; both
  /// read "N+" when Gmail has more of the label's inbox threads than were fetched.
  public static func bundleCounts(threads: Int, unread: Int, more: Bool, todos: Int = 0)
    -> BundleCounts
  {
    let plus = more ? "+" : ""
    return BundleCounts(
      threads: "\(threads + todos)\(plus)", unread: unread > 0 ? "\(unread)\(plus) new" : nil)
  }

  /// returns a closed bundle row's line after its senders, as the pieces of each name it shows.
  ///
  /// the pieces are drawn joined by " · ": the items trimmed, a todo's as `StyledText.plainPieces` has it,
  /// blank and repeated ones (the same shown text) left out, the first `lineItems`.
  public static func bundleLine(_ items: [BundleLineItem]) -> [[PlainPiece]] {
    var kept: [[PlainPiece]] = []
    var shown: [String] = []
    for item in items {
      let pieces =
        item.todo
        ? StyledText.plainPieces(item.text) : [PlainPiece(text: JavaScriptText.trim(item.text))]
      let text = pieces.map(\.text).joined()
      if !text.isEmpty && !shown.contains(text) {
        shown.append(text)
        kept.append(pieces)
      }
      if kept.count == lineItems { break }
    }
    return kept
  }

  /// returns the threads Done all, or a swipe on a bundle, acts on: its loaded threads but pinned
  /// ones, then the label's inbox threads Gmail listed but those it listed as pinned, each once.
  public static func bundleSweepIds(
    shown: [SweptThread], listed: [String], pinned: [String]
  ) -> [String] {
    let skip = Set(pinned)
    return uniqued(
      shown.filter { thread in !thread.pinned }.map(\.id)
        + listed.filter { id in !skip.contains(id) })
  }

  /// returns whether a bundle's Pin all is Unpin all: it shows at least one thread or todo, every
  /// one is pinned, and Gmail has no more of the label's.
  public static func bundleUnpinsAll(shown: [SweptThread], todosPinned: [Bool], more: Bool)
    -> Bool
  {
    !more && shown.count + todosPinned.count > 0 && shown.allSatisfy(\.pinned)
      && todosPinned.allSatisfy { pinned in pinned }
  }

  /// returns the bundle labels a page of history touched: a message carrying the label was added,
  /// deleted or relabeled, or the label itself was added or removed; in `bundleLabelIds` order.
  public static func touchedBundles(_ records: [HistoryRecord], bundleLabelIds: [String])
    -> [String]
  {
    var touched = Set<String>()
    for record in records {
      for entry in (record.messagesAdded ?? []) + (record.messagesDeleted ?? []) {
        touched.formUnion(entry.message.labelIds ?? [])
      }
      for entry in (record.labelsAdded ?? []) + (record.labelsRemoved ?? []) {
        touched.formUnion(entry.message.labelIds ?? [])
        touched.formUnion(entry.labelIds ?? [])
      }
    }
    return bundleLabelIds.filter { id in touched.contains(id) }
  }

  /// returns a paged list after a fresh first page: the page, then the loaded ids past the old
  /// position of the page's last thread it already had; nil when the page shares nothing with it.
  public static func mergeFirstPage(existing: [String], page: [String]) -> [String]? {
    let position = Dictionary(
      existing.enumerated().map { index, id in (id, index) },
      uniquingKeysWith: { _, later in later })
    guard let last = page.last(where: { id in position[id] != nil }),
      let lastPosition = position[last]
    else { return nil }
    let onPage = Set(page)
    let tail = existing[(lastPosition + 1)...].filter { id in !onPage.contains(id) }
    return page + tail
  }

  /// returns whether a thread with these labels belongs in the inbox and its bundles: it carries
  /// `INBOX` and neither `SPAM` nor `TRASH`.
  public static func inInbox(_ labelIds: [String]) -> Bool {
    labelIds.contains("INBOX") && !labelIds.contains("SPAM") && !labelIds.contains("TRASH")
  }

  /// returns the bundle labels whose next page to fetch now: Gmail has more, no page is on its way
  /// and the last didn't fail, and the bundle has no thread left, or is open with fewer than
  /// `firstPage`, its end on screen, or fewer than `pagerAhead` threads past the open one.
  public static func bundlesToTopUp(_ bundles: [BundleSupply]) -> [String] {
    bundles.filter { bundle in
      let openNeeds =
        bundle.open
        && (bundle.shown < firstPage || bundle.endShown
          || (bundle.afterOpen.map { after in after < pagerAhead } ?? false))
      return bundle.more && !bundle.loading && !bundle.failed && (bundle.shown == 0 || openNeeds)
    }
    .map(\.labelId)
  }

  // what follows `CATEGORY_` in a category's id, as JavaScript's `/^CATEGORY_(.+)$/` reads it.
  private static func categoryName(_ id: String) -> String? {
    let prefix = "CATEGORY_"
    guard id.hasPrefix(prefix) else { return nil }
    let rest = String(id.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
    let lineBreaks: Set<UInt32> = [0x0A, 0x0D, 0x2028, 0x2029]
    if rest.isEmpty
      || rest.unicodeScalars.contains(where: { scalar in
        lineBreaks.contains(scalar.value)
      })
    {
      return nil
    } else {
      return rest
    }
  }

  // whether a label name may be named in a query (`/^[\p{L}\p{N} /-]+$/u`): Gmail's documentation
  // doesn't say how `label:` reads any other characters.
  private static func isQuerySafe(_ name: String) -> Bool {
    !name.isEmpty
      && name.unicodeScalars.allSatisfy { scalar in
        JavaScriptText.isLetterOrNumber(scalar.value) || scalar == " " || scalar == "/"
          || scalar == "-"
      }
  }

  private static func uniqued(_ ids: [String]) -> [String] {
    var seen = Set<String>()
    return ids.filter { id in seen.insert(id).inserted }
  }
}

/// an email's subject, or a todo's text (style markers and all), as a closed bundle row's line
/// names it.
public struct BundleLineItem: Sendable, Hashable {
  /// the subject or the todo's text.
  public let text: String
  /// whether it is a todo's text.
  public let todo: Bool

  /// a bundle line item.
  public init(text: String, todo: Bool) {
    self.text = text
    self.todo = todo
  }
}
