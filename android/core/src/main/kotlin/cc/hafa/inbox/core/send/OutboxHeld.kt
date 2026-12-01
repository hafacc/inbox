package cc.hafa.inbox.core.send

// Port of shared/src/outbox-held.ts: a send made on the device gets its outbox doc only once Gmail
// has saved its draft, so offline it has none yet; until then the Outbox lists it as held on the
// device, and a kept draft whose doc went unseen is dropped. Both run
// shared/testdata/outbox-held-fixtures.json.

/** What a held send's row says in place of its time or status. */
const val HELD_SEND_STATUS = "Waiting for a connection"

/** A send queued on the device, as [heldSendIds] sees it. */
data class QueuedSend(
    /** the draft's id on this device */
    val localId: String,
    /** the outbox doc it writes or rewrites, once it has an id */
    val outboxId: String?,
    /** whether this device has written its outbox doc already */
    val docWritten: Boolean,
)

/**
 * The local ids of queued sends the Outbox lists as held on the device: those with no outbox doc
 * yet, neither written by this device nor among the docs ([docIds]) it has heard of.
 */
fun heldSendIds(sends: Iterable<QueuedSend>, docIds: Iterable<String>): List<String> {
    val known = docIds.toSet()
    return sends.filter { send -> !send.docWritten && (send.outboxId == null || send.outboxId !in known) }.map { it.localId }
}

/** A draft kept on the device, as [goneSendDrafts] sees it. */
data class KeptSendDraft(
    /** the draft's id on this device */
    val localId: String,
    /** the outbox doc its send was written as, once written */
    val outboxId: String?,
    /** whether a send is waiting to write (or rewrite) its doc */
    val sendWaiting: Boolean,
    /** whether it changed since Gmail last got it */
    val dirty: Boolean,
    /** whether it was discarded, Gmail's copy still to be deleted */
    val deleted: Boolean,
)

/**
 * The local ids of kept drafts whose send is over though this device never saw it sent: each
 * names an outbox doc of which no doc, nor a Bcc copy's, is left among [docIds] (deleted by
 * another device once sent, or canceled there), has no send waiting and owes Gmail nothing, so
 * Gmail holds all there is of it. A doc this device wrote and hasn't heard back from yet
 * ([unheard]) doesn't count as gone. Asked only once the outbox has loaded from the server.
 */
fun goneSendDrafts(drafts: Iterable<KeptSendDraft>, docIds: Iterable<String>, unheard: Iterable<String>): List<String> {
    val sends = docIds.map(::baseOutboxId).toSet()
    val waiting = unheard.toSet()
    return drafts.filter { draft ->
        val outboxId = draft.outboxId
        outboxId != null && !draft.sendWaiting && !draft.dirty && !draft.deleted && outboxId !in sends && outboxId !in waiting
    }.map { it.localId }
}
