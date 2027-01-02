// which threads a device keeps with their bodies for reading offline, and which of its other saved
// copies (lists, rows) it drops first. Ported from shared/src/offline-set.ts; runs
// shared/testdata/offline-set-fixtures.json.

/// a thread as the offline set weighs it.
public struct OfflineSetThread: Sendable, Hashable, Codable {
  /// gmail thread id.
  public let id: String
  /// every label on any of its messages.
  public let labelIds: [String]
  /// its newest message's date, epoch milliseconds.
  public let newestAt: Int64
  /// when it was last opened on this device, epoch milliseconds, or nil if never.
  public let openedAt: Int64?
  /// whether any of its messages is encrypted.
  public let encrypted: Bool

  /// an offline thread.
  public init(id: String, labelIds: [String], newestAt: Int64, openedAt: Int64?, encrypted: Bool) {
    self.id = id
    self.labelIds = labelIds
    self.newestAt = newestAt
    self.openedAt = openedAt
    self.encrypted = encrypted
  }
}

/// why a thread is saved, most important first: in the inbox (pinned ones too) or snoozed;
/// holding a draft; encrypted (Gmail can't search it); with a message in the last days; opened in
/// the last days.
public enum OfflineTier: String, Sendable, Hashable, Codable {
  /// in the inbox or snoozed.
  case inbox
  /// holding a draft.
  case draft
  /// encrypted.
  case encrypted
  /// with a message in the last days.
  case recent
  /// opened in the last days.
  case opened
}

/// which threads stay saved, in the order they are worth fetching, and which go.
public struct OfflinePlan: Sendable, Hashable, Codable {
  /// kept: the inbox tier newest first, then drafts, encrypted and recent newest first, then
  /// opened most recent first.
  public let keep: [String]
  /// dropped: in no tier, or past the cap.
  public let drop: [String]
}

/// one Gmail search a full rebuild lists.
public struct OfflineQuery: Sendable, Hashable, Codable {
  /// the search.
  public let query: String
  /// most threads worth listing from it, or nil for all.
  public let cap: Int?
}

/// the offline set's rules.
public enum OfflineSet {
  /// most threads saved with bodies but encrypted mail; those in the inbox, snoozed or with a
  /// draft are kept past it.
  public static let threadCap = 3_000
  /// most encrypted threads saved past the inbox, apart from `threadCap`.
  public static let encryptedThreadCap = 10_000
  /// gmail's search for encrypted mail: PGP/MIME's payload file, or an inline block.
  public static let encryptedMailQuery = "{filename:encrypted.asc \"BEGIN PGP MESSAGE\"}"
  /// gmail's search for every thread with a draft, all of which are saved.
  public static let draftQuery = "in:draft"
  /// days of mail saved besides the inbox, unless the device's setting says otherwise.
  public static let defaultDays = 30
  /// the most days of mail the setting allows.
  public static let maxDays = 30

  private static let dayMs: Int64 = 24 * 60 * 60 * 1000
  private static let inbox = "INBOX"
  private static let draft = "DRAFT"
  private static let spam = "SPAM"
  private static let trash = "TRASH"

  /// a day count clamped to the setting's range, whole days; nil or not finite is the default.
  public static func offlineDays(_ days: Double?) -> Int {
    if let days, days.isFinite {
      return Int(min(Double(maxDays), max(0, days.rounded(.down))))
    } else {
      return defaultDays
    }
  }

  /// why `thread` is saved, or nil when it isn't.
  ///
  /// `snoozed` says whether a snooze is still ahead.
  public static func offlineTier(
    _ thread: OfflineSetThread, snoozed: Bool, days: Int, now: Int64
  ) -> OfflineTier? {
    let labels = thread.labelIds
    if snoozed || labels.contains(inbox) { return .inbox }
    if labels.contains(draft) { return .draft }
    let hidden = labels.contains(spam) || labels.contains(trash)
    if thread.encrypted && !hidden { return .encrypted }
    let since = now - Int64(days) * dayMs
    if days > 0 && thread.newestAt >= since && !hidden { return .recent }
    if days > 0, let openedAt = thread.openedAt, openedAt >= since {
      return .opened
    } else {
      return nil
    }
  }

  /// split threads into those kept and those dropped.
  ///
  /// Every inbox-tier thread and every thread with a draft is kept. Encrypted threads fill up to
  /// `encryptedCap`, newest first; one past it is weighed as recent or opened mail when it is
  /// either. Recent and opened threads fill what the inbox and drafts leave of `cap`, so past it
  /// the least recently opened go first, then the oldest recent ones.
  public static func offlinePlan(
    _ threads: [OfflineSetThread], snoozed: Set<String>, days: Int, now: Int64,
    cap: Int = threadCap, encryptedCap: Int = encryptedThreadCap
  ) -> OfflinePlan {
    var inboxTier: [OfflineSetThread] = []
    var drafts: [OfflineSetThread] = []
    var encrypted: [OfflineSetThread] = []
    var recent: [OfflineSetThread] = []
    var opened: [OfflineSetThread] = []
    var drop: [String] = []
    func place(_ thread: OfflineSetThread, _ tier: OfflineTier?) {
      switch tier {
      case .inbox: inboxTier.append(thread)
      case .draft: drafts.append(thread)
      case .encrypted: encrypted.append(thread)
      case .recent: recent.append(thread)
      case .opened: opened.append(thread)
      case nil: drop.append(thread.id)
      }
    }
    for thread in threads {
      place(
        thread, offlineTier(thread, snoozed: snoozed.contains(thread.id), days: days, now: now))
    }
    func byNewest(_ left: OfflineSetThread, _ right: OfflineSetThread) -> Bool {
      if left.newestAt != right.newestAt {
        return left.newestAt > right.newestAt
      } else {
        return JavaScriptText.precedes(left.id, right.id)
      }
    }
    inboxTier.sort(by: byNewest)
    drafts.sort(by: byNewest)
    encrypted.sort(by: byNewest)
    let keptEncrypted = Array(encrypted.prefix(max(0, encryptedCap)))
    for thread in encrypted.dropFirst(keptEncrypted.count) {
      let plain = OfflineSetThread(
        id: thread.id, labelIds: thread.labelIds, newestAt: thread.newestAt,
        openedAt: thread.openedAt, encrypted: false)
      place(plain, offlineTier(plain, snoozed: false, days: days, now: now))
    }
    recent.sort(by: byNewest)
    opened.sort { left, right in
      let leftOpened = left.openedAt ?? 0
      let rightOpened = right.openedAt ?? 0
      if leftOpened != rightOpened {
        return leftOpened > rightOpened
      } else {
        return JavaScriptText.precedes(left.id, right.id)
      }
    }
    let rest = (recent + opened).map(\.id)
    let room = min(rest.count, max(0, cap - inboxTier.count - drafts.count))
    return OfflinePlan(
      keep: inboxTier.map(\.id) + drafts.map(\.id) + keptEncrypted.map(\.id) + rest[..<room],
      drop: drop + rest[room...])
  }

  /// the Gmail searches a full rebuild lists, in the order their threads are fetched: the inbox,
  /// then every thread with a draft, then (with `days` above 0) every thread with a message in
  /// the last `days` days, then encrypted mail.
  public static func offlineQueries(days: Int) -> [OfflineQuery] {
    var queries = [
      OfflineQuery(query: "in:inbox", cap: nil), OfflineQuery(query: draftQuery, cap: nil),
    ]
    if days > 0 { queries.append(OfflineQuery(query: "newer_than:\(days)d", cap: threadCap)) }
    queries.append(OfflineQuery(query: encryptedMailQuery, cap: encryptedThreadCap))
    return queries
  }

  /// the keys to drop so at most `cap` remain: the least recently used.
  public static func evictionKeys(_ usage: [(key: String, usedAt: Int64)], cap: Int) -> [String] {
    if usage.count <= cap {
      return []
    } else {
      return usage.sorted { left, right in left.usedAt < right.usedAt }
        .prefix(usage.count - cap)
        .map(\.key)
    }
  }

  /// the keys to drop from a saved store.
  ///
  /// those `expired` says are too old, then the least recently used past `cap`. Keys without a
  /// recorded use count as never used; keys `kept` names are never dropped and don't count toward
  /// the cap.
  public static func pruneKeys(
    _ keys: [String], usage: [String: Int64], cap: Int,
    expired: (String, Int64) -> Bool = { _, _ in false }, kept: Set<String> = []
  ) -> [String] {
    var dropped: [String] = []
    var counted: [(key: String, usedAt: Int64)] = []
    for key in keys where !kept.contains(key) {
      let usedAt = usage[key] ?? 0
      if expired(key, usedAt) {
        dropped.append(key)
      } else {
        counted.append((key, usedAt))
      }
    }
    return dropped + evictionKeys(counted, cap: cap)
  }
}
