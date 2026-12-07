package cc.hafa.inbox.core.mail

import cc.hafa.inbox.core.gmail.ListOptions

// How a device's saved copy syncs with Gmail: from its own history id when it has one, otherwise
// by a full rebuild, and when that id moves on, and which lists the filled copy answers. A port of
// shared/src/offline-sync.ts; both run shared/testdata/offline-sync-fixtures.json.

/** How a sync brings the saved copy up to date. */
enum class SyncMode {
    /** `history.list` from the saved history id */
    INCREMENTAL,

    /** list every thread the saved set holds and read those that changed */
    REBUILD,
}

/** How reading every page of `history.list` went. */
enum class HistoryRead {
    /** every page came back */
    COMPLETE,

    /** Gmail answered 404: the id is too old, so only a rebuild catches up */
    EXPIRED,

    /** a page failed otherwise (offline, a limit): try again at the next sync */
    FAILED,
}

/** What follows reading history. */
enum class HistoryNext {
    /** apply what it says */
    APPLY,

    /** rebuild the saved copy */
    REBUILD,

    /** stop until the next sync */
    STOP,
}

/**
 * How the next sync runs: from the saved history id once a rebuild filled the saved copy, a
 * rebuild before that (the first fill, or one cut short) or with no id.
 */
fun syncMode(historyId: String?, filled: Boolean): SyncMode =
    if (historyId != null && filled) SyncMode.INCREMENTAL else SyncMode.REBUILD

/** What follows reading history: apply what it says, rebuild, or stop until the next sync. */
fun afterHistory(read: HistoryRead): HistoryNext = when (read) {
    HistoryRead.COMPLETE -> HistoryNext.APPLY
    HistoryRead.EXPIRED -> HistoryNext.REBUILD
    HistoryRead.FAILED -> HistoryNext.STOP
}

/** How a sync went. */
data class SyncRun(
    /** how it ran */
    val mode: SyncMode,
    /** every history page, or every list page of a rebuild, came back */
    val listed: Boolean,
    /** every thread read it asked for came back (one Gmail no longer has counts as read) */
    val read: Boolean,
    /** the history id it brings the copy to; null when that read failed */
    val reached: String?,
)

/** The saved copy's state after a sync. */
data class SyncState(
    /** history id the next sync reads from */
    val historyId: String?,
    /** whether a rebuild completed, so lists are built from the saved copy */
    val filled: Boolean,
)

/**
 * The state after [run], from the state before it. The history id moves on only after a sync that
 * came back whole, so a failed one is tried again from where it started; a rebuild that came back
 * whole fills the copy. A rebuild cut short leaves the copy as filled as it was.
 */
fun syncAfter(before: SyncState, run: SyncRun): SyncState =
    if (run.listed && run.read && run.reached != null) {
        SyncState(run.reached, before.filled || run.mode == SyncMode.REBUILD)
    } else {
        before
    }

/** Whether a rebuild may drop saved threads it didn't list: only once every list page came back. */
fun dropsUnlisted(mode: SyncMode, listed: Boolean): Boolean = mode == SyncMode.REBUILD && listed

// Whether history id [historyId] is past [reached]; an unreadable one isn't.
private fun newerThan(historyId: String, reached: String): Boolean =
    runCatching { compareHistoryIds(historyId, reached) > 0 }.getOrDefault(false)

/**
 * The state the saved copy keeps after [run] ([syncAfter]), holding on to a history id newer than
 * the one the run reached: a rebuild reaches the id from its start, and history syncs running
 * beside it may have moved past that.
 */
fun settledState(before: SyncState, run: SyncRun): SyncState {
    val after = syncAfter(before, run)
    val kept = before.historyId
    val reached = after.historyId
    return if (kept != null && reached != null && newerThan(kept, reached)) after.copy(historyId = kept) else after
}

private val DECIMAL = Regex("\\d+")

/**
 * Whether a thread read whole at history id [read] may replace its saved record at [saved] (null:
 * none saved): not when the saved one is newer, as a history sync updated it while the read was
 * out. An id that isn't a decimal number on either side lets it replace.
 */
fun replacesSaved(saved: String?, read: String): Boolean =
    saved == null || !DECIMAL.matches(saved) || !DECIMAL.matches(read) || !newerThan(saved, read)

/**
 * The labels a list of the inbox's own threads asks for, when the filled saved copy can answer it:
 * the inbox, a bundle, pinned, and focus mode's query. Its query may only leave bundles out
 * (`-label:`, `-category:`), which the inbox's rows do anyway, or ask for pinned mail
 * ([FOCUS_QUERY], as [PINNED_LABEL]). Null for any other list.
 */
fun savedListLabels(options: ListOptions): List<String>? {
    if (Labels.INBOX !in options.labelIds || options.includeSpamTrash) return null
    val extra = mutableListOf<String>()
    for (term in options.query.orEmpty().split(Regex("\\s+"))) {
        when {
            term.isEmpty() || term.startsWith("-label:") || term.startsWith("-category:") -> Unit
            term == FOCUS_QUERY -> extra += PINNED_LABEL
            else -> return null
        }
    }
    return (options.labelIds + extra).distinct()
}
