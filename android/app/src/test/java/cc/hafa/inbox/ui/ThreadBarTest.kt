package cc.hafa.inbox.ui

import cc.hafa.inbox.core.mail.ThreadAction
import cc.hafa.inbox.core.mail.ThreadTodoAction
import cc.hafa.inbox.core.mail.threadActionPlaces
import cc.hafa.inbox.core.mail.threadActions
import org.junit.Assert.assertEquals
import org.junit.Test

/** the open thread's action bar and its More sheet: names and tones of their actions, as the approved design draws them. */
class ThreadBarTest {
    private fun bar(labelIds: List<String>, snoozed: Boolean = false, unread: Boolean = false, todo: ThreadTodoAction? = null): Pair<List<String>, List<String>> {
        val places = threadActionPlaces(threadActions(labelIds, snoozed, unread, todo, hasSender = true))
        return places.bar.map { threadBarAction(it, snoozed, inBar = true).label } to places.more.map { threadBarAction(it, snoozed, inBar = false).label }
    }

    @Test
    fun anInboxThreadHasDoneSnoozePinAndLabelThenMore() {
        val (slots, more) = bar(listOf("INBOX"))
        assertEquals(listOf("Done", "Snooze", "Pin", "Label"), slots)
        assertEquals(listOf("Mark unread", "Report spam", "Delete"), more)
    }

    @Test
    fun anUnreadThreadHasAddTodoAndMarkReadInMore() {
        val (_, more) = bar(listOf("INBOX", "UNREAD"), unread = true, todo = ThreadTodoAction.ADD)
        assertEquals(listOf("Add todo", "Mark read", "Report spam", "Delete"), more)
    }

    @Test
    fun aTrashedThreadHasOneSlotFewerAndMovesToTheInboxFromMore() {
        val (slots, more) = bar(listOf("TRASH"))
        assertEquals(listOf("Snooze", "Pin", "Label"), slots)
        assertEquals("Move to inbox", more.last())
    }

    @Test
    fun aSnoozedThreadsBarSaysSnoozeAndItsIdIsTheAction() {
        assertEquals("Snooze", threadBarAction(ThreadAction.SNOOZE, snoozed = true, inBar = true).label)
        assertEquals("Change snooze time", threadBarAction(ThreadAction.SNOOZE, snoozed = true, inBar = false).label)
        assertEquals(ThreadAction.DELETE, ThreadAction.valueOf(threadBarAction(ThreadAction.DELETE, snoozed = false, inBar = false).id))
    }

    @Test
    fun tones() {
        assertEquals(ToolTone.DONE, threadTool(ThreadAction.DONE, snoozed = false).tone)
        assertEquals(ToolTone.PLAIN, threadTool(ThreadAction.SPAM, snoozed = false).tone)
        assertEquals(ToolTone.DANGER, threadTool(ThreadAction.DELETE, snoozed = false).tone)
        assertEquals(ToolTone.ON, threadTool(ThreadAction.UNPIN, snoozed = false).tone)
        assertEquals(ToolTone.PLAIN, threadTool(ThreadAction.READ, snoozed = false).tone)
        assertEquals(ToolTone.PLAIN, threadTool(ThreadAction.PIN, snoozed = false).tone)
    }

    @Test
    fun everyActionHasAName() {
        for (action in ThreadAction.entries) assert(threadTool(action, snoozed = false).label.isNotEmpty())
    }
}
