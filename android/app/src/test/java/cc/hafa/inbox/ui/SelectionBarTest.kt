package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import cc.hafa.inbox.core.mail.SelectedStatus
import cc.hafa.inbox.core.mail.SelectedThread
import cc.hafa.inbox.core.mail.SelectedTodo
import cc.hafa.inbox.core.mail.selectionOffer
import cc.hafa.inbox.ui.theme.InboxTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * the selection's top bar holds Clear, the count and Select all; its actions are the bottom action bar's slots (Done,
 * Snooze, Pin, Label) and its More sheet.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w412dp-h900dp", application = Application::class)
class SelectionBarTest {
    @get:Rule
    val compose = createComposeRule()

    private fun actionsFor(threads: List<SelectedThread>, todos: List<SelectedTodo> = emptyList(), bundlePins: Boolean = false): SelectionActions =
        selectionBarActions(selectionOffer(threads, todos, bundlePins))

    private fun labels(actions: SelectionActions): Pair<List<String>, List<String>> = actions.bar.map { it.label } to actions.more.map { it.label }

    @Test
    fun theTopBarHoldsClearTheCountAndSelectAllInOrder() {
        compose.setContent {
            InboxTheme(darkTheme = false) {
                SelectionTopBar(count = 2, allSelected = false, onClear = {}, onSelectAll = {})
            }
        }
        val lefts = listOf(
            compose.onNodeWithContentDescription("Clear selection"),
            compose.onNodeWithText("2 selected"),
            compose.onNodeWithContentDescription("Select all"),
        ).map { it.fetchSemanticsNode().boundsInRoot.left }
        assertEquals(lefts.sorted(), lefts)
    }

    @Test
    fun inboxThreadsHaveDoneSnoozePinAndLabelAndTheRestInMore() {
        val threads = listOf(
            SelectedThread("a", listOf("INBOX", "UNREAD"), SelectedStatus.NONE),
            SelectedThread("b", listOf("INBOX"), SelectedStatus.NONE),
        )
        assertEquals(listOf("Done", "Snooze", "Pin", "Label") to listOf("Mark read", "Report spam", "Delete"), labels(actionsFor(threads)))
    }

    @Test
    fun aWokenThreadOutOfTheInboxOffersMoveToInboxInDonesSlot() {
        val (bar, more) = labels(actionsFor(listOf(SelectedThread("a", listOf("Label_1"), SelectedStatus.LAPSED))))
        assertEquals("Move to inbox", bar.first())
        assertEquals(false, (bar + more).contains("Done"))
    }

    @Test
    fun trashThreadsOfferMoveToInboxLastInMore() {
        val (bar, more) = labels(actionsFor(listOf(SelectedThread("a", listOf("TRASH"), SelectedStatus.NONE))))
        assertEquals(listOf("Snooze", "Pin", "Label"), bar)
        assertEquals("Move to inbox", more.last())
    }

    @Test
    fun todosAloneAndMixedHaveTheSameFiveAsThreads() {
        val todos = listOf(SelectedTodo("t1", done = false, pinned = false), SelectedTodo("t2", done = false, pinned = true))
        assertEquals(listOf("Done", "Snooze", "Pin", "Label") to listOf("Delete"), labels(actionsFor(emptyList(), todos)))
        val threads = listOf(SelectedThread("a", listOf("INBOX"), SelectedStatus.NONE))
        assertEquals(listOf("Done", "Snooze", "Pin", "Label") to listOf("Delete"), labels(actionsFor(threads, todos)))
    }

    @Test
    fun pinnedEverythingOffersUnpinAndABundleCanTurnItBackToPin() {
        val todos = listOf(SelectedTodo("t1", done = false, pinned = true))
        val plain = actionsFor(emptyList(), todos)
        assertEquals("Unpin", plain.bar[2].label)
        val bundled = actionsFor(emptyList(), todos, bundlePins = true)
        assertEquals("Pin", bundled.bar[2].label)
    }

    @Test
    fun theActionBarShowsItsSlotsAndMoreAndRunsAPick() {
        val actions = actionsFor(listOf(SelectedThread("a", listOf("INBOX"), SelectedStatus.NONE)))
        val picked = mutableListOf<String>()
        var more = 0
        compose.setContent {
            InboxTheme(darkTheme = false) {
                ActionBar(actions.bar, onPick = { picked += it.id }, onMore = { more++ })
            }
        }
        compose.onNodeWithContentDescription("Label").performClick()
        compose.onNodeWithContentDescription("More actions").performClick()
        compose.waitForIdle()
        assertEquals(listOf("LABEL"), picked)
        assertEquals(1, more)
    }
}
