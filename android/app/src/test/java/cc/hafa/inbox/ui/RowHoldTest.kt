package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import cc.hafa.inbox.core.gmail.GmailLabel
import cc.hafa.inbox.core.mail.ListEntry
import cc.hafa.inbox.core.mail.ListEvent
import cc.hafa.inbox.core.mail.LoadedList
import cc.hafa.inbox.core.mail.MailModel
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.Row
import cc.hafa.inbox.core.mail.SectionEntry
import cc.hafa.inbox.core.mail.SectionModel
import cc.hafa.inbox.core.mail.SnoozeStatus
import cc.hafa.inbox.core.mail.ThreadSummary
import cc.hafa.inbox.core.mail.TodoEntry
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.core.mail.bundleRowKey
import cc.hafa.inbox.core.todo.Todo
import cc.hafa.inbox.data.TodoSnapshot
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * holding a row selects it, anywhere on it, as TalkBack's long press does; one selected already stays so. Holding a
 * bundle, closed or its open header, selects the whole bundle. The rows' TalkBack actions stay their swipes', then
 * Label, Pin, Delete and Report spam (a todo's Pin and Delete, a bundle's Done all, Snooze all, Pin all and Delete all).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h800dp", application = Application::class)
class RowHoldTest {
    @get:Rule
    val compose = createComposeRule()

    private val now = System.currentTimeMillis()
    private val calls = mutableListOf<String>()

    private val rowActions = RowActions(
        list = { event ->
            when (event) {
                is ListEvent.Pick -> calls += "pick:${event.key}"
                is ListEvent.Tap -> calls += "tap:${event.key}"
                else -> Unit
            }
        },
        tap = { calls += "open:$it" }, done = {}, snooze = {}, togglePin = {}, wakeNow = {}, loadMoreBundle = {},
        doneBundle = { labelId, _ -> calls += "doneBundle:$labelId" },
        doneSection = {}, labelSettings = {}, loadMore = {},
        act = { id, action -> calls += "act:$id:${action.name}" },
        pinBundle = { labelId, _ -> calls += "pinBundle:$labelId" },
        selectBundle = { calls += "selectBundle:$it" },
        toggleBundle = { calls += "toggleBundle:$it" },
    )

    private val todoActions = TodoActions(
        toggleDone = {}, wake = {}, snooze = {}, togglePin = { calls += "pin:$it" }, delete = { calls += "delete:$it" },
        startEditing = { calls += "edit:$it" }, edit = { _, _ -> }, finishEditing = {}, enter = { true },
    )

    private fun thread(id: String, labelIds: List<String>): ThreadSummary = ThreadSummary(
        id = id,
        historyId = "1",
        subject = "Subject $id",
        snippet = "",
        senders = listOf(Person("Sender $id", "$id@example.com")),
        messageCount = 1,
        lastDate = now - 60_000L,
        labelIds = labelIds,
        unread = false,
    )

    private fun row(id: String, labelIds: List<String> = listOf("INBOX")): Row {
        val summary = thread(id, labelIds)
        return Row(summary, SnoozeStatus.NONE, null, summary.lastDate)
    }

    private val bundle = ListEntry.Group("Label_1", listOf(row("b1", listOf("INBOX", "Label_1")), row("b2", listOf("INBOX", "Label_1"))))

    private fun show(
        entries: List<SectionEntry<Row>>,
        todos: List<Todo> = emptyList(),
        steps: List<ListEvent<Row, Todo>> = emptyList(),
        bundles: Set<String> = emptySet(),
    ) {
        val sections = listOf(SectionModel("today", "Today", entries, canDoneAll = true))
        val model = MailModel(
            email = "me@example.com",
            now = now,
            view = View.INBOX,
            todosOn = todos.isNotEmpty(),
            todos = todos,
            labels = listOf(GmailLabel("Label_1", "Errands")),
            lists = mapOf(View.INBOX.key to LoadedList(loaded = true)),
        )
        val listed = steps.fold(model.listing(sections)) { shown, event -> shown.step(event) }
        compose.setContent {
            ThreadList(
                listed,
                rowActions,
                PaddingValues(),
                todos = TodoSnapshot(enabled = true, loaded = true, todos = todos, placed = todos),
                todoActions = todoActions,
                selectedBundles = bundles,
            )
        }
        compose.waitForIdle()
    }

    private fun hold(node: SemanticsNodeInteraction) {
        node.performTouchInput { longClick() }
        compose.waitForIdle()
    }

    private fun talkBackLabels(node: SemanticsNodeInteraction): List<String> =
        node.fetchSemanticsNode().config.getOrNull(SemanticsActions.CustomActions).orEmpty().map { it.label }

    private fun withActions(label: String) = SemanticsMatcher("has $label") { node ->
        node.config.getOrNull(SemanticsActions.CustomActions)?.any { it.label == label } == true
    }

    @Test
    fun anEmailHeldAnywhereSelectsItAndOpensNothing() {
        show(listOf(ListEntry.Single(row("t1"))))
        hold(compose.onNodeWithText("Subject t1"))
        assertEquals(listOf("pick:t1"), calls)
    }

    @Test
    fun anEmailAlreadySelectedStaysSelectedWhenHeld() {
        show(listOf(ListEntry.Single(row("t1"))), steps = listOf(ListEvent.Pick("t1", range = false)))
        hold(compose.onNodeWithText("Subject t1"))
        assertEquals(emptyList<String>(), calls)
    }

    @Test
    fun talkBacksLongPressSelectsAnEmailAndItsActionsAreTheSwipesThenLabelPinDeleteAndSpam() {
        show(listOf(ListEntry.Single(row("t1"))))
        val node = compose.onNode(withActions("Delete"))
        assertEquals(listOf("Done", "Snooze", "Label", "Pin", "Delete", "Report spam"), talkBackLabels(node))
        node.performSemanticsAction(SemanticsActions.OnLongClick)
        compose.waitForIdle()
        assertEquals(listOf("pick:t1"), calls)
        val label = node.fetchSemanticsNode().config[SemanticsActions.CustomActions].first { it.label == "Label" }
        compose.runOnIdle { label.action() }
        assertEquals(listOf("pick:t1", "act:t1:LABEL"), calls)
    }

    @Test
    fun aTodoHeldOnItsTextSelectsItAndTalkBacksLongPressDoesToo() {
        val todo = Todo.new("a", "Pay rent", now - 60_000L)
        show(listOf(TodoEntry(todo)), todos = listOf(todo))
        hold(compose.onNodeWithText("Pay rent"))
        assertEquals(listOf("pick:todo:a"), calls)
        compose.onNode(withActions("Delete")).performSemanticsAction(SemanticsActions.OnLongClick)
        compose.waitForIdle()
        assertEquals(listOf("pick:todo:a", "pick:todo:a"), calls)
        assertEquals(listOf("Pin", "Delete"), talkBackLabels(compose.onNode(withActions("Delete"))).takeLast(2))
    }

    @Test
    fun aTodoSelectedAfterItFirstShowedStaysSelectedWhenHeld() {
        val todo = Todo.new("a", "Pay rent", now - 60_000L)
        val sections = listOf(SectionModel("today", "Today", listOf<SectionEntry<Row>>(TodoEntry(todo)), canDoneAll = true))
        val model = MailModel(
            email = "me@example.com",
            now = now,
            view = View.INBOX,
            todosOn = true,
            todos = listOf(todo),
            lists = mapOf(View.INBOX.key to LoadedList(loaded = true)),
        )
        var listed by mutableStateOf(model.listing(sections))
        compose.setContent {
            ThreadList(
                listed,
                rowActions,
                PaddingValues(),
                todos = TodoSnapshot(enabled = true, loaded = true, todos = listOf(todo), placed = listOf(todo)),
                todoActions = todoActions,
            )
        }
        compose.waitForIdle()
        hold(compose.onNodeWithText("Pay rent"))
        compose.runOnIdle { listed = listed.step(ListEvent.Pick("todo:a", range = false)) }
        compose.waitForIdle()
        hold(compose.onNodeWithText("Pay rent"))
        assertEquals(listOf("pick:todo:a"), calls)
    }

    @Test
    fun aClosedBundleHeldSelectsTheWholeBundle() {
        show(listOf(bundle))
        hold(compose.onNodeWithText("Errands"))
        assertEquals(listOf("selectBundle:Label_1"), calls)
    }

    @Test
    fun anOpenBundlesHeaderHeldSelectsTheBundleAndATapStillClosesIt() {
        show(listOf(bundle), steps = listOf(ListEvent.Tap(bundleRowKey("Label_1"))), bundles = setOf("Label_1"))
        hold(compose.onAllNodesWithText("Errands")[0])
        compose.onAllNodesWithText("Errands")[0].performClick()
        compose.waitForIdle()
        assertEquals(listOf("selectBundle:Label_1", "tap:${bundleRowKey("Label_1")}"), calls)
    }

    @Test
    fun whileAnythingIsSelectedATapOnAClosedBundleTogglesIt() {
        show(listOf(bundle, ListEntry.Single(row("t1"))), steps = listOf(ListEvent.Pick("t1", range = false)))
        compose.onNodeWithText("Errands").performClick()
        compose.waitForIdle()
        assertEquals(listOf("toggleBundle:Label_1"), calls)
    }

    @Test
    fun talkBackOffersABundlesSwipesPinAllAndDeleteAllAndItsLongPressSelectsIt() {
        show(listOf(bundle))
        val node = compose.onNode(withActions("Pin all"))
        assertEquals(listOf("Done all", "Snooze all", "Pin all", "Delete all"), talkBackLabels(node))
        val pin = node.fetchSemanticsNode().config[SemanticsActions.CustomActions].first { it.label == "Pin all" }
        compose.runOnIdle { pin.action() }
        node.performSemanticsAction(SemanticsActions.OnLongClick)
        compose.waitForIdle()
        assertEquals(listOf("pinBundle:Label_1", "selectBundle:Label_1"), calls)
    }
}
