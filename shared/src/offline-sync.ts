// How a device's saved copy syncs with Gmail: from its own history id when it has one, otherwise
// by a full rebuild, and when that id moves on, and which lists the filled copy answers. Android
// :core mail/OfflineSync.kt and InboxCore List/OfflineSync.swift are the same; all run
// shared/testdata/offline-sync-fixtures.json.

import { PINNED_LABEL } from "./arrival-bundles";
import { FOCUS_QUERY } from "./focus";
import { compareHistoryIds } from "./wake";

const INBOX = "INBOX";

/** How a sync brings the saved copy up to date. */
export type SyncMode =
  /** `history.list` from the saved history id */
  | "incremental"
  /** list every thread the saved set holds and read those that changed */
  | "rebuild";

/**
 * How the next sync runs: from the saved history id once a rebuild filled the saved copy, a
 * rebuild before that (the first fill, or one cut short) or with no id.
 */
export function syncMode(historyId: string | null, filled: boolean): SyncMode {
  return historyId !== null && filled ? "incremental" : "rebuild";
}

/** How reading every page of `history.list` went. */
export type HistoryRead =
  /** every page came back */
  | "complete"
  /** Gmail answered 404: the id is too old, so only a rebuild catches up */
  | "expired"
  /** a page failed otherwise (offline, a limit): try again at the next sync */
  | "failed";

/** What follows reading history: apply what it says, rebuild, or stop until the next sync. */
export function afterHistory(read: HistoryRead): "apply" | "rebuild" | "stop" {
  return read === "complete"
    ? "apply"
    : read === "expired"
      ? "rebuild"
      : "stop";
}

/** How a sync went. */
export type SyncRun = {
  /** how it ran */
  mode: SyncMode;
  /** every history page, or every list page of a rebuild, came back */
  listed: boolean;
  /** every thread read it asked for came back (one Gmail no longer has counts as read) */
  read: boolean;
  /**
   * the history id it brings the copy to: the last history page's, or for a rebuild the profile's
   * read before listing; null when that read failed
   */
  reached: string | null;
};

/** The saved copy's state after a sync. */
export type SyncState = {
  /** history id the next sync reads from */
  historyId: string | null;
  /** whether a rebuild completed, so lists are built from the saved copy */
  filled: boolean;
};

/**
 * The state after `run`, from the state before it. The history id moves on only after a sync that
 * came back whole, so a failed one is tried again from where it started; a rebuild that came back
 * whole fills the copy. A rebuild cut short leaves the copy as filled as it was.
 */
export function syncAfter(before: SyncState, run: SyncRun): SyncState {
  const whole = run.listed && run.read && run.reached !== null;
  if (!whole) return before;
  return {
    historyId: run.reached,
    filled: before.filled || run.mode === "rebuild",
  };
}

/** Whether a rebuild may drop saved threads it didn't list: only once every list page came back. */
export function dropsUnlisted(run: Pick<SyncRun, "mode" | "listed">): boolean {
  return run.mode === "rebuild" && run.listed;
}

// Whether history id `historyId` is past `reached`; an unreadable one isn't.
function newerThan(historyId: string, reached: string): boolean {
  try {
    return compareHistoryIds(historyId, reached) > 0;
  } catch {
    return false;
  }
}

/**
 * The state the saved copy keeps after `run` ({@link syncAfter}), holding on to a history id newer
 * than the one the run reached: a rebuild reaches the id from its start, and history syncs running
 * beside it may have moved past that.
 */
export function settledState(before: SyncState, run: SyncRun): SyncState {
  const after = syncAfter(before, run);
  const kept = before.historyId;
  const reached = after.historyId;
  return kept !== null && reached !== null && newerThan(kept, reached)
    ? { ...after, historyId: kept }
    : after;
}

/**
 * Whether a thread read whole at history id `read` may replace its saved record at `saved` (null:
 * none saved): not when the saved one is newer, as a history sync updated it while the read was
 * out. An id that isn't a decimal number on either side lets it replace.
 */
export function replacesSaved(saved: string | null, read: string): boolean {
  const decimal = /^\d+$/;
  return (
    saved === null ||
    !decimal.test(saved) ||
    !decimal.test(read) ||
    !newerThan(saved, read)
  );
}

/** The parts of a thread list's request that say whether the saved copy can answer it. */
export type SavedListRequest = {
  /** labels every thread must have */
  labelIds?: readonly string[];
  /** Gmail search query */
  q?: string | null;
  /** whether spam and trash are searched too */
  includeSpamTrash?: boolean;
};

/**
 * The labels a list of the inbox's own threads asks for, when the filled saved copy can answer it:
 * the inbox, a bundle (INBOX and its label), pinned (INBOX and STARRED), and focus mode's query.
 * Its query may only leave bundles out (`-label:`, `-category:`), which the inbox's rows do anyway,
 * or ask for pinned mail (`is:starred`, as STARRED). Null for any other list.
 */
export function savedListLabels(request: SavedListRequest): string[] | null {
  const labels = request.labelIds ?? [];
  if (!labels.includes(INBOX) || request.includeSpamTrash) return null;
  const extra: string[] = [];
  for (const term of (request.q ?? "").split(/\s+/)) {
    if (term === "" || /^-(label|category):/.test(term)) continue;
    if (term === FOCUS_QUERY) extra.push(PINNED_LABEL);
    else return null;
  }
  return [...new Set([...labels, ...extra])];
}
