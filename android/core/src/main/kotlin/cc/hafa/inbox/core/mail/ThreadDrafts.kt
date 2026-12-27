package cc.hafa.inbox.core.mail

import kotlinx.serialization.Serializable

/** A message of a Gmail thread as the draft rule sees it. */
@Serializable
data class GmailThreadMessage(
    /** Gmail message id */
    val id: String,
    /** whether Gmail has it as a draft (the `DRAFT` label) */
    val draft: Boolean,
)

/** Where a draft this device holds stands. */
enum class LocalDraftState {
    /** being written, or kept to finish later */
    DRAFT,

    /** thrown away; Gmail's copy may not be deleted yet */
    DELETED,

    /** sent from this device; Gmail hasn't shown the sent message yet */
    SENDING,

    /** its send scheduled from this device; Gmail may not show its last save yet */
    SCHEDULED,

    /** sent from this device and gone; a thread or listing read before may still hold its draft */
    SENT,
}

/** A draft of the thread this device holds. */
data class LocalThreadDraft(
    /** the draft's id on this device */
    val localId: String,
    /** Gmail message id of the draft as last saved there; null before it reaches Gmail */
    val messageId: String?,
    /** where it stands */
    val state: LocalDraftState,
    /** when it last changed, epoch milliseconds */
    val updatedAt: Long,
    /** Gmail message ids of its earlier saves, which a thread read before its last save still holds */
    val formerMessageIds: List<String> = emptyList(),
)

/** One entry of a thread as it shows. */
sealed interface ThreadEntry {
    /** A sent or received message, Gmail's copy. */
    data class Message(
        /** Gmail message id */
        val id: String,
    ) : ThreadEntry

    /** A draft only Gmail has. */
    data class Draft(
        /** Gmail message id */
        val id: String,
    ) : ThreadEntry

    /** A draft (or a message being sent) as this device holds it. */
    data class Local(
        /** the draft's id on this device */
        val localId: String,
        /** whether it is being sent */
        val sending: Boolean,
    ) : ThreadEntry

    /** A send the Outbox holds. */
    data class Scheduled(
        /** Gmail message id of its draft; null before it reaches Gmail */
        val id: String?,
        /** this device's copy of it, when it holds one */
        val localId: String?,
    ) : ThreadEntry
}

/**
 * The entries a thread shows, in order, from Gmail's messages and this device's drafts.
 *
 * Gmail's messages keep their order ([messages] oldest first). A Gmail draft that a local draft
 * saved (its message id, or one of its earlier saves') shows the local one in its place, or nothing
 * when it was deleted or sent. A sent message Gmail has is shown as Gmail's, whatever the device
 * holds for it. Local drafts Gmail doesn't have yet (not deleted or sent) go at the end, oldest
 * change first. A draft in the Outbox (its Gmail message id in [outbox]) is a scheduled entry
 * instead, Gmail's copy or the device's, unless the device holds it as sending, threw it away or
 * sent it; so is a draft the device holds as scheduled, before Gmail has it or shows its last save.
 * Scheduled entries come last, each once, in the order their drafts would have shown. Matches
 * web's `shared/src/thread-drafts.ts`.
 */
fun threadEntries(messages: List<GmailThreadMessage>, local: List<LocalThreadDraft>, outbox: Set<String> = emptySet()): List<ThreadEntry> {
    val byMessage = mutableMapOf<String, LocalThreadDraft>()
    local.forEach { draft -> draft.formerMessageIds.forEach { byMessage[it] = draft } }
    local.forEach { draft -> draft.messageId?.let { byMessage[it] = draft } }
    val placed = mutableSetOf<String>()
    val entries = mutableListOf<ThreadEntry>()
    val scheduled = mutableListOf<ThreadEntry>()
    val seen = mutableSetOf<String>()
    fun schedule(id: String?, held: LocalThreadDraft?) {
        val key = if (held == null) "message:$id" else "local:${held.localId}"
        if (seen.add(key)) scheduled += ThreadEntry.Scheduled(held?.messageId ?: id, held?.localId)
    }
    for (message in messages) {
        val held = byMessage[message.id]
        if (held != null) placed += held.localId
        when {
            !message.draft -> entries += ThreadEntry.Message(message.id)
            held == null -> if (message.id in outbox) schedule(message.id, null) else entries += ThreadEntry.Draft(message.id)
            shows(held, outbox) -> entries += localEntry(held)
            held.state != LocalDraftState.DELETED && held.state != LocalDraftState.SENT -> schedule(message.id, held)
        }
    }
    local
        .filter { it.localId !in placed }
        .sortedWith(compareBy<LocalThreadDraft> { it.updatedAt }.thenBy { it.localId })
        .forEach { draft ->
            when {
                shows(draft, outbox) -> entries += localEntry(draft)
                draft.state == LocalDraftState.SCHEDULED || (draft.state == LocalDraftState.DRAFT && draft.messageId != null) ->
                    schedule(draft.messageId, draft)
            }
        }
    return entries + scheduled
}

/**
 * Whether a thread's row says it has a draft: what its open thread shows ([threadEntries]) holds a
 * draft, Gmail's or this device's, and not one being sent. Matches web's `hasDraft`.
 */
fun hasDraft(messages: List<GmailThreadMessage>, local: List<LocalThreadDraft>, outbox: Set<String> = emptySet()): Boolean =
    threadEntries(messages, local, outbox).any { it is ThreadEntry.Draft || (it is ThreadEntry.Local && !it.sending) }

/**
 * whether a thread Gmail's listing puts in Drafts shows there: it holds a draft its open thread
 * would show as one ([hasDraft]), so not one whose every draft is being sent, sent, scheduled or
 * thrown away here, or held by the Outbox. A thread whose messages hold no draft at all (read
 * before the draft Gmail listed it for) shows, as nothing says otherwise. Matches web's
 * `draftsListShows`.
 */
fun draftsListShows(messages: List<GmailThreadMessage>, local: List<LocalThreadDraft>, outbox: Set<String> = emptySet()): Boolean =
    messages.none { it.draft } || hasDraft(messages, local, outbox)

/** What a thread's row says of its mail not sent yet. */
enum class RowDraftMark {
    /** a send of it failed */
    NOT_SENT,

    /** it has a draft */
    DRAFT,

    /** it has a send the Outbox holds, and no draft */
    SCHEDULED,
}

/**
 * What a thread's row says of its mail not sent yet, null for nothing. Not sent when a send of it
 * failed ([failed]: a failed outbox doc names its thread, see `OutboxDrafts.failedThreadIds`), else
 * Draft when it has a draft ([hasDraft]), else Scheduled when it has a send the Outbox holds: [scheduled] (an outbox doc,
 * Gmail's listing or a send queued here names its thread, see `OutboxDrafts.sendThreadIds`), or its
 * entries ([threadEntries]) hold a scheduled one. A thread this device is sending a message
 * of says neither, so a send with undo isn't Scheduled while its undo lasts. Matches web's
 * `rowDraftMark`.
 */
fun rowDraftMark(
    messages: List<GmailThreadMessage>,
    local: List<LocalThreadDraft>,
    outbox: Set<String> = emptySet(),
    scheduled: Boolean = false,
    failed: Boolean = false,
): RowDraftMark? = when {
    failed -> RowDraftMark.NOT_SENT
    hasDraft(messages, local, outbox) -> RowDraftMark.DRAFT
    local.any { it.state == LocalDraftState.SENDING } -> null
    scheduled || threadEntries(messages, local, outbox).any { it is ThreadEntry.Scheduled } -> RowDraftMark.SCHEDULED
    else -> null
}

private fun shows(draft: LocalThreadDraft, outbox: Set<String>): Boolean = when (draft.state) {
    LocalDraftState.DELETED, LocalDraftState.SCHEDULED, LocalDraftState.SENT -> false
    LocalDraftState.SENDING -> true
    LocalDraftState.DRAFT -> draft.messageId == null || draft.messageId !in outbox
}

private fun localEntry(draft: LocalThreadDraft): ThreadEntry =
    ThreadEntry.Local(draft.localId, draft.state == LocalDraftState.SENDING)

private const val SNIPPET_LENGTH = 200
private val IMAGE_RE = Regex("""!\[[^\]]*]\([^)]*\)""")
private val LINK_RE = Regex("""\[([^\]]*)]\([^)]*\)""")
private val MARK_RE = Regex("""[*_~`#>\\]""")
private val SPACE_RE = Regex("""\s+""")

/** A draft's first words for its line in the thread: its markdown body as plain text. */
fun draftSnippet(markdown: String): String =
    markdown
        .replace(IMAGE_RE, " ")
        .replace(LINK_RE, "$1")
        .replace(MARK_RE, "")
        .replace(SPACE_RE, " ")
        .trim()
        .take(SNIPPET_LENGTH)

/**
 * The thread whose draft opens in place of a thread a tap on its row, or Enter on it, just opened:
 * in Drafts a row opens its draft in the composer, a reply's too, and the thread stays closed. Null
 * outside Drafts, for any other step (a thread opened from outside the list opens as usual), or
 * when the step opened nothing new. Web's `draftsOpening`.
 */
fun draftsOpening(inDrafts: Boolean, event: ListEvent<*, *>, openBefore: String?, openAfter: String?): String? {
    val fromRow = event is ListEvent.Tap || event == ListEvent.Enter
    return openAfter.takeIf { inDrafts && fromRow && it != null && it != openBefore }
}

/** A draft the device keeps a record of, for [heldDraftStates]. */
data class KeptDraftRecord(
    /** the draft's id on this device */
    val localId: String,
    /** whether the record is a delete waiting for Gmail */
    val deleted: Boolean,
)

/** A draft the device holds, as [heldDraftStates] gives it. */
data class HeldDraftState(
    /** the draft's id on this device */
    val localId: String,
    /** where it stands */
    val state: LocalDraftState,
    /** whether the device keeps a record of it (else only this session's memory knows it) */
    val kept: Boolean,
)

/**
 * The drafts this device holds and where each stands (shared rule, see web `heldDraftStates`).
 * Every [kept] record is one: deleted when it is a delete or was [thrown] away here, else sending
 * when it is [sending], else sent when its send from here went ([sent]), else scheduled when its
 * send was [scheduled] here, else a draft. A draft with no record is held only while thrown away
 * (deleted), sending, sent or scheduled, so it is never a draft: only a draft whose record the
 * device still keeps can be listed and opened. Kept records come first in their order, then the
 * rest, thrown away before sending before sent before scheduled, each once.
 */
fun heldDraftStates(
    kept: List<KeptDraftRecord>,
    thrown: List<String>,
    sending: List<String>,
    scheduled: List<String> = emptyList(),
    sent: List<String> = emptyList(),
): List<HeldDraftState> {
    val thrownSet = thrown.toSet()
    val sendingSet = sending.toSet()
    val sentSet = sent.toSet()
    val scheduledSet = scheduled.toSet()
    val seen = mutableSetOf<String>()
    val held = mutableListOf<HeldDraftState>()
    for (record in kept) {
        if (!seen.add(record.localId)) continue
        val state = when {
            record.deleted || record.localId in thrownSet -> LocalDraftState.DELETED
            record.localId in sendingSet -> LocalDraftState.SENDING
            record.localId in sentSet -> LocalDraftState.SENT
            record.localId in scheduledSet -> LocalDraftState.SCHEDULED
            else -> LocalDraftState.DRAFT
        }
        held += HeldDraftState(record.localId, state, kept = true)
    }
    for (localId in thrown + sending + sent + scheduled) {
        if (!seen.add(localId)) continue
        val state = when (localId) {
            in thrownSet -> LocalDraftState.DELETED
            in sendingSet -> LocalDraftState.SENDING
            in sentSet -> LocalDraftState.SENT
            else -> LocalDraftState.SCHEDULED
        }
        held += HeldDraftState(localId, state, kept = false)
    }
    return held
}
