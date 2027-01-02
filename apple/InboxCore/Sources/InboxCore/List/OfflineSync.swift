// how a device's saved copy syncs with Gmail: from its own history id when it has one, otherwise
// by a full rebuild, and when that id moves on, and which lists the filled copy answers. Ported
// from shared/src/offline-sync.ts; runs shared/testdata/offline-sync-fixtures.json.

/// how a sync brings the saved copy up to date.
public enum SyncMode: String, Sendable, Hashable, Codable {
  /// `history.list` from the saved history id.
  case incremental
  /// list every thread the saved set holds and read those that changed.
  case rebuild
}

/// how reading every page of `history.list` went.
public enum HistoryRead: String, Sendable, Hashable, Codable {
  /// every page came back.
  case complete
  /// gmail answered 404: the id is too old, so only a rebuild catches up.
  case expired
  /// a page failed otherwise (offline, a limit): try again at the next sync.
  case failed
}

/// what follows reading history: apply what it says, rebuild, or stop until the next sync.
public enum AfterHistory: String, Sendable, Hashable, Codable {
  /// apply what history says.
  case apply
  /// rebuild.
  case rebuild
  /// stop until the next sync.
  case stop
}

/// how a sync went.
public struct SyncRun: Sendable, Hashable, Codable {
  /// how it ran.
  public let mode: SyncMode
  /// every history page, or every list page of a rebuild, came back.
  public let listed: Bool
  /// every thread read it asked for came back (one Gmail no longer has counts as read).
  public let read: Bool
  /// the history id it brings the copy to: the last history page's, or for a rebuild the
  /// profile's read before listing; nil when that read failed.
  public let reached: String?

  /// a sync run.
  public init(mode: SyncMode, listed: Bool, read: Bool, reached: String?) {
    self.mode = mode
    self.listed = listed
    self.read = read
    self.reached = reached
  }
}

/// the saved copy's state after a sync.
public struct SyncState: Sendable, Hashable, Codable {
  /// history id the next sync reads from.
  public let historyId: String?
  /// whether a rebuild completed, so lists are built from the saved copy.
  public let filled: Bool

  /// a sync state.
  public init(historyId: String?, filled: Bool) {
    self.historyId = historyId
    self.filled = filled
  }
}

/// offline sync rules.
public enum OfflineSync {
  /// how the next sync runs: from the saved history id once a rebuild filled the saved copy, a
  /// rebuild before that (the first fill, or one cut short) or with no id.
  public static func syncMode(historyId: String?, filled: Bool) -> SyncMode {
    historyId != nil && filled ? .incremental : .rebuild
  }

  /// what follows reading history.
  public static func afterHistory(_ read: HistoryRead) -> AfterHistory {
    switch read {
    case .complete: .apply
    case .expired: .rebuild
    case .failed: .stop
    }
  }

  /// the state after `run`, from the state before it.
  ///
  /// The history id moves on only after a sync that came back whole; a rebuild that came back whole
  /// fills the copy. A rebuild cut short leaves the copy as filled as it was.
  public static func syncAfter(_ before: SyncState, run: SyncRun) -> SyncState {
    if run.listed && run.read, let reached = run.reached {
      return SyncState(historyId: reached, filled: before.filled || run.mode == .rebuild)
    } else {
      return before
    }
  }

  /// whether a rebuild may drop saved threads it didn't list: only once every list page came
  /// back.
  public static func dropsUnlisted(mode: SyncMode, listed: Bool) -> Bool {
    mode == .rebuild && listed
  }

  /// the state the saved copy keeps after `run` (``syncAfter(_:run:)``), holding on to a history
  /// id newer than the one the run reached: a rebuild reaches the id from its start, and history
  /// syncs running beside it may have moved past that.
  public static func settledState(_ before: SyncState, run: SyncRun) -> SyncState {
    let after = syncAfter(before, run: run)
    guard let kept = before.historyId, let reached = after.historyId,
      Wake.compareHistoryIds(kept, reached) > 0
    else { return after }
    return SyncState(historyId: kept, filled: after.filled)
  }

  /// whether a thread read whole at history id `read` may replace its saved record at `saved`.
  ///
  /// `saved` is nil when none is saved. It may not when the saved one is newer, as a history sync
  /// updated it while the read was out. An id that isn't a decimal number on either side lets it
  /// replace.
  public static func replacesSaved(_ saved: String?, read: String) -> Bool {
    func decimal(_ text: String) -> Bool {
      !text.isEmpty && text.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }
    if let saved, decimal(saved), decimal(read) {
      return Wake.compareHistoryIds(saved, read) <= 0
    } else {
      return true
    }
  }

  /// the labels a list of the inbox's own threads asks for, when the filled saved copy can answer
  /// it.
  ///
  /// the inbox, a bundle, pinned, and focus mode's query. Its query may only leave bundles out
  /// (`-label:`, `-category:`), which the inbox's rows do anyway, or ask for pinned mail
  /// (`is:starred`, as `STARRED`). Nil for any other list.
  public static func savedListLabels(
    labelIds: [String], query: String?, includeSpamTrash: Bool
  ) -> [String]? {
    guard labelIds.contains("INBOX"), !includeSpamTrash else { return nil }
    var extra: [String] = []
    for term in (query ?? "").split(whereSeparator: \.isWhitespace).map(String.init) {
      if term.hasPrefix("-label:") || term.hasPrefix("-category:") {
        continue
      } else if term == "is:starred" {
        extra.append("STARRED")
      } else {
        return nil
      }
    }
    var seen: Set<String> = []
    return (labelIds + extra).filter { seen.insert($0).inserted }
  }
}
