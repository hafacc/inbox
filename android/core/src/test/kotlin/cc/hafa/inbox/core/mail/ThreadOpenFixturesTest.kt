package cc.hafa.inbox.core.mail

import cc.hafa.inbox.core.gmail.GmailMessage
import cc.hafa.inbox.core.gmail.GmailThread
import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** Runs `shared/testdata/thread-open-fixtures.json`, so threads open the same way as on web. */
class ThreadOpenFixturesTest {
    private fun messagesOf(case: Map<String, Any?>): List<MessageView> {
        val messages = (case["messages"] as List<*>).map { message ->
            message as Map<*, *>
            val unread = message["unread"] as Boolean
            GmailMessage(id = message["id"] as String, threadId = "t", labelIds = if (unread) listOf("UNREAD") else emptyList())
        }
        return threadDetail(GmailThread(id = "t", messages = messages)).messages
    }

    @Test
    fun open() {
        for (case in Fixtures.cases(Fixtures.threadOpen, "open")) {
            val state = threadOpenState(messagesOf(case))
            val expect = case["expect"] as Map<*, *>
            assertEquals(case["name"] as String, expect["expanded"], state.expanded)
            assertEquals(case["name"] as String, expect["scrollTo"], state.scrollTo)
        }
    }

    @Test
    fun collapse() {
        for (case in Fixtures.cases(Fixtures.threadOpen, "collapse")) {
            val messages = messagesOf(case)
            val runs = olderRuns(messages)
            assertEquals(case["name"] as String, case["expect"], runs)
            assertFalse(case["name"] as String, threadOpenState(messages).scrollTo in runs.flatten())
        }
    }

    @Test
    fun fold() {
        for (case in Fixtures.cases(Fixtures.threadOpen, "fold")) {
            val items = (case["items"] as List<*>).map { it as Map<*, *> }
            @Suppress("UNCHECKED_CAST")
            val runs = case["runs"] as List<List<String>>
            val rows = foldOlder(items, { item -> (item["id"] as String).takeIf { item["message"] as Boolean } }, runs).map { row ->
                when (row) {
                    is ThreadRow.Item -> mapOf("item" to row.item["id"])
                    is ThreadRow.Older -> mapOf("older" to row.ids)
                }
            }
            assertEquals(case["name"] as String, case["expect"], rows)
        }
    }
}
