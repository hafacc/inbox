package cc.hafa.inbox.mail

import cc.hafa.inbox.core.mail.GmailThreadMessage
import cc.hafa.inbox.core.mail.LocalThreadDraft
import cc.hafa.inbox.core.mail.MessageView
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.RowDraftMark
import cc.hafa.inbox.core.mail.ThreadDetail
import cc.hafa.inbox.core.mail.ThreadEntry
import cc.hafa.inbox.core.mail.ThreadSummary
import cc.hafa.inbox.core.mail.rowDraftMark
import cc.hafa.inbox.core.mail.threadEntries
import cc.hafa.inbox.core.send.OutboxDrafts

/** A draft this device holds, as its thread shows it. */
data class LocalDraft(
    /** where it stands, for the thread rule */
    val draft: LocalThreadDraft,
    /** the Gmail thread of a reply */
    val threadId: String?,
    /** the body's first words */
    val snippet: String,
    /** the Gmail thread it is in once saved there, a new message's own one too */
    val draftThreadId: String? = null,
    /** `To` */
    val to: List<Person> = emptyList(),
    /** `Bcc` */
    val bcc: List<Person> = emptyList(),
    /** subject */
    val subject: String = "",
    /** the outbox doc its send has, or will write */
    val outboxId: String? = null,
    /** when its send held on this device goes (epoch milliseconds), before its doc is written */
    val sendAt: Long? = null,
)

/** One entry of an open thread as it shows. */
sealed interface ThreadItem {
    /** A sent or received message. */
    data class Message(
        /** the message */
        val message: MessageView,
    ) : ThreadItem

    /** A draft only Gmail has. */
    data class Draft(
        /** the draft's message */
        val message: MessageView,
    ) : ThreadItem

    /** A draft, or a message being sent, as this device holds it. */
    data class Local(
        /** the draft */
        val draft: LocalDraft,
        /** whether it is being sent */
        val sending: Boolean,
    ) : ThreadItem

    /** A send the Outbox holds. */
    data class Scheduled(
        /** Gmail message id of its draft; null before it reaches Gmail */
        val messageId: String?,
        /** the body's first words */
        val snippet: String,
        /** this device's copy of it, when it holds one */
        val local: LocalDraft? = null,
    ) : ThreadItem
}

/**
 * What an open thread shows, in order: its messages and drafts, with this device's drafts of the
 * thread in place of Gmail's copies, and the drafts the Outbox holds ([outbox], their message ids)
 * as scheduled sends at the end ([threadEntries]).
 */
fun threadItems(detail: ThreadDetail, local: List<LocalDraft>, outbox: Set<String> = emptySet()): List<ThreadItem> {
    val gmail = (detail.messages.map { it to false } + detail.drafts.map { it to true }).sortedBy { it.first.date }
    val byId = gmail.associate { (message, _) -> message.id to message }
    val mine = local.filter { it.threadId in detail.threadIds }
    val byLocal = mine.associateBy { it.draft.localId }
    return threadEntries(gmail.map { (message, draft) -> GmailThreadMessage(message.id, draft) }, mine.map { it.draft }, outbox).mapNotNull { entry ->
        when (entry) {
            is ThreadEntry.Message -> byId[entry.id]?.let { ThreadItem.Message(it) }
            is ThreadEntry.Draft -> byId[entry.id]?.let { ThreadItem.Draft(it) }
            is ThreadEntry.Local -> byLocal[entry.localId]?.let { ThreadItem.Local(it, entry.sending) }
            is ThreadEntry.Scheduled -> {
                val held = entry.localId?.let(byLocal::get) ?: entry.id?.let { id -> mine.firstOrNull { it.draft.messageId == id } }
                ThreadItem.Scheduled(entry.id, entry.id?.let(byId::get)?.snippet ?: held?.snippet.orEmpty(), held)
            }
        }
    }
}

/**
 * What the row of [thread] says of its mail not sent yet ([rowDraftMark]): Not sent for a failed
 * send, else Draft as its open thread would show a draft line, else Scheduled for a send the Outbox
 * holds. [threadIds] are the Gmail
 * threads it stands for (a joined row's each), [local] this device's drafts, [outbox] the drafts
 * the Outbox holds. Matches web's `rowDraftMark`.
 */
fun rowDraftMark(thread: ThreadSummary, threadIds: List<String>, local: List<LocalDraft>, outbox: OutboxDrafts = OutboxDrafts()): RowDraftMark? =
    rowDraftMark(
        thread.gmailMessages,
        local.filter { it.threadId in threadIds }.map { it.draft },
        outbox.messageIds,
        threadIds.any { it in outbox.sendThreadIds },
        threadIds.any { it in outbox.failedThreadIds },
    )
