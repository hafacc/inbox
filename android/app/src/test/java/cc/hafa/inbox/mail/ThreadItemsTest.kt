package cc.hafa.inbox.mail

import cc.hafa.inbox.core.mail.GmailThreadMessage
import cc.hafa.inbox.core.mail.LocalDraftState
import cc.hafa.inbox.core.mail.LocalThreadDraft
import cc.hafa.inbox.core.mail.MessageBody
import cc.hafa.inbox.core.mail.MessageView
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.RowDraftMark
import cc.hafa.inbox.core.mail.ThreadDetail
import cc.hafa.inbox.core.mail.ThreadSummary
import cc.hafa.inbox.core.send.OutboxDrafts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Drafts and messages being sent in an open thread, from Gmail and this device. */
class ThreadItemsTest {
    private fun message(id: String, date: Long) =
        MessageView(id, Person("", "sam@example.com"), emptyList(), date, id, false, MessageBody(null, null, emptyList(), emptyList()))

    private fun local(localId: String, messageId: String?, state: LocalDraftState, threadId: String = "t") =
        LocalDraft(LocalThreadDraft(localId, messageId, state, 1), threadId, "local $localId")

    private fun shown(items: List<ThreadItem>): List<String> = items.map { item ->
        when (item) {
            is ThreadItem.Message -> "message:${item.message.id}"
            is ThreadItem.Draft -> "draft:${item.message.id}"
            is ThreadItem.Local -> "${if (item.sending) "sending" else "local"}:${item.draft.draft.localId}"
            is ThreadItem.Scheduled -> "scheduled:${item.messageId}:${item.local?.draft?.localId}"
        }
    }

    @Test
    fun draftsShowInPlaceWithTheDevicesCopiesOverGmails() {
        val detail = ThreadDetail(
            "t",
            "1",
            "Lease",
            messages = listOf(message("m1", 1000), message("m2", 3000)),
            drafts = listOf(message("d1", 2000), message("d2", 4000), message("d3", 5000)),
        )
        val items = threadItems(
            detail,
            listOf(
                local("a", "d2", LocalDraftState.DRAFT),
                local("b", "d3", LocalDraftState.DELETED),
                local("c", null, LocalDraftState.SENDING),
                local("other", null, LocalDraftState.DRAFT, threadId = "elsewhere"),
            ),
        )
        assertEquals(listOf("message:m1", "draft:d1", "message:m2", "local:a", "sending:c"), shown(items))
    }

    @Test
    fun aSentMessageGmailHasReplacesTheOneBeingSent() {
        val detail = ThreadDetail("t", "1", "Lease", messages = listOf(message("m1", 1000), message("d1", 2000)))
        assertEquals(listOf("message:m1", "message:d1"), shown(threadItems(detail, listOf(local("a", "d1", LocalDraftState.SENDING)))))
    }

    private fun summary(vararg messages: GmailThreadMessage) =
        ThreadSummary("t", "1", "Lease", "", emptyList(), 1, 1000, emptyList(), false, gmailMessages = messages.toList())

    @Test
    fun aRowSaysDraftForGmailsDraftOrThisDevicesInAnyThreadItStandsFor() {
        val plain = summary(GmailThreadMessage("m1", false))
        val drafted = summary(GmailThreadMessage("m1", false), GmailThreadMessage("d1", true))
        val draft = RowDraftMark.DRAFT
        assertNull(rowDraftMark(plain, listOf("t"), emptyList()))
        assertEquals(draft, rowDraftMark(drafted, listOf("t"), emptyList()))
        assertNull(rowDraftMark(drafted, listOf("t"), listOf(local("a", "d1", LocalDraftState.DELETED))))
        assertEquals(RowDraftMark.SCHEDULED, rowDraftMark(drafted, listOf("t"), emptyList(), OutboxDrafts(messageIds = setOf("d1"))))
        assertEquals(draft, rowDraftMark(plain, listOf("t"), listOf(local("a", null, LocalDraftState.DRAFT))))
        assertNull(rowDraftMark(plain, listOf("t"), listOf(local("a", null, LocalDraftState.SENDING))))
        val reply = local("a", null, LocalDraftState.DRAFT, threadId = "split")
        assertNull(rowDraftMark(plain, listOf("t"), listOf(reply)))
        assertEquals(draft, rowDraftMark(plain, listOf("t", "split"), listOf(reply)))
        assertEquals(RowDraftMark.SCHEDULED, rowDraftMark(plain, listOf("t", "split"), emptyList(), OutboxDrafts(sendThreadIds = setOf("split"))))
        assertEquals(RowDraftMark.NOT_SENT, rowDraftMark(drafted, listOf("t", "split"), emptyList(), OutboxDrafts(failedThreadIds = setOf("split"))))
    }

    @Test
    fun aNeverSavedReplyScheduledHereShowsScheduledAtOnce() {
        val detail = ThreadDetail("t", "1", "Lease", messages = listOf(message("m1", 1000)))
        val scheduled = local("a", null, LocalDraftState.SCHEDULED).copy(sendAt = 9000)
        val items = threadItems(detail, listOf(scheduled))
        assertEquals(listOf("message:m1", "scheduled:null:a"), shown(items))
        assertEquals("local a", (items.last() as ThreadItem.Scheduled).snippet)
        assertEquals(RowDraftMark.SCHEDULED, rowDraftMark(summary(GmailThreadMessage("m1", false)), listOf("t"), listOf(scheduled)))
    }

    @Test
    fun aResavedDraftScheduledHereShowsOneScheduledLineOverGmailsStaleCopy() {
        val detail = ThreadDetail("t", "1", "Lease", messages = listOf(message("m1", 1000)), drafts = listOf(message("d1", 2000)))
        val resaved = LocalDraft(LocalThreadDraft("a", "d2", LocalDraftState.SCHEDULED, 1, listOf("d1")), "t", "local a")
        val items = threadItems(detail, listOf(resaved))
        assertEquals(listOf("message:m1", "scheduled:d2:a"), shown(items))
        assertEquals("local a", (items.last() as ThreadItem.Scheduled).snippet)
        val stale = summary(GmailThreadMessage("m1", false), GmailThreadMessage("d1", true))
        assertEquals(RowDraftMark.SCHEDULED, rowDraftMark(stale, listOf("t"), listOf(resaved)))
    }
}
