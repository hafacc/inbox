package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import cc.hafa.inbox.core.gmail.HttpResponse
import cc.hafa.inbox.core.gmail.HttpTransport
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.mail.ListEvent
import cc.hafa.inbox.core.mail.ThreadAction
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.core.mail.bundleRowKey
import cc.hafa.inbox.core.todo.TodoState
import cc.hafa.inbox.mail.MailState
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.util.UUID

/**
 * Undo after a Done swipe brings the row back without doing it again: a row that leaves before its
 * swipe settles must not come back still dismissed.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h2000dp", application = Application::class)
class SwipeUndoTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Application = RuntimeEnvironment.getApplication()

    private object Tokens : TokenSource {
        override suspend fun get(): String = "token"
        override fun invalidate() = Unit
    }

    @Before
    fun setUp() {
        if (FirebaseApp.getApps(context).isEmpty()) {
            FirebaseApp.initializeApp(
                context,
                FirebaseOptions.Builder().setApiKey("k").setApplicationId("1:1:android:1").setProjectId("p").build(),
            )
        }
    }

    private fun thread(id: String, date: String) =
        """{"id":"$id","historyId":"5","messages":[{"id":"m$id","threadId":"$id","labelIds":["INBOX"],"historyId":"5",""" +
            """"internalDate":"$date","snippet":"hi","payload":{"mimeType":"text/plain","headers":[""" +
            """{"name":"From","value":"ana@example.com"},{"name":"Subject","value":"Plans $id"},""" +
            """{"name":"Message-ID","value":"<m$id@x>"}],"body":{"size":2,"data":"aGk"}}}]}"""

    private val gmail = HttpTransport { _, url, _, _ ->
        val path = url.substringAfter("/users/me").substringBefore("?")
        when {
            path == "/threads" && "STARRED" in url -> HttpResponse(200, "{}")
            path == "/threads" -> HttpResponse(200, """{"threads":[{"id":"t1","historyId":"5"},{"id":"t2","historyId":"5"}]}""")
            path == "/threads/t1" -> HttpResponse(200, thread("t1", "1000"))
            path == "/threads/t2" -> HttpResponse(200, thread("t2", "2000"))
            path == "/profile" -> HttpResponse(200, """{"emailAddress":"me@example.com","historyId":"7"}""")
            path == "/labels" -> HttpResponse(200, """{"labels":[{"id":"Label_1","name":"Work","type":"user"}]}""")
            path.startsWith("/labels/") -> HttpResponse(200, """{"id":"DRAFT"}""")
            else -> HttpResponse(200, "{}")
        }
    }

    private fun awaitTrue(what: String, check: () -> Boolean) {
        repeat(200) {
            ShadowLooper.idleMainLooper()
            compose.waitForIdle()
            if (check()) return
            Thread.sleep(25)
        }
        error("never: $what")
    }

    private fun settle(times: Int = 20) = repeat(times) {
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(50)
        Thread.sleep(20)
    }

    @Test
    fun aTodoInAnOpenBundleIsDoneOnce() = swipeThenUndo(bundled = true, thread = false)

    @Test
    fun aTodoIsDoneOnce() = swipeThenUndo(bundled = false, thread = false)

    @Test
    fun aThreadIsDoneOnce() = swipeThenUndo(bundled = false, thread = true)

    private fun swipeThenUndo(bundled: Boolean, thread: Boolean) {
        var clock = 0L
        var runs = 0
        val state = MailState(
            context = context, uid = "swipe-undo-${UUID.randomUUID()}", email = "me@example.com", tokens = Tokens,
            firestore = FirebaseFirestore.getInstance(), onPendingChanges = {}, onNotificationDoneFailed = {},
            focusOn = MutableStateFlow(false), transport = gmail, gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
        state.todos.setEnabled(true)
        state.setLabelPrefs("Label_1", mapOf("bundle" to true))
        val rowActions = RowActions(
            list = state::dispatch, tap = { state.dispatch(ListEvent.Tap(it)) },
            done = {
                runs++
                state.done(it)
            },
            act = { id, action ->
                if (action == ThreadAction.DONE) {
                    runs++
                    state.done(listOf(id))
                }
            },
            snooze = {}, togglePin = {}, wakeNow = {}, loadMoreBundle = {},
            doneBundle = { labelId, ids -> state.doneBundle(labelId, ids) }, doneSection = {}, labelSettings = {}, loadMore = {},
        )
        val todoActions = TodoActions(
            toggleDone = {
                runs++
                state.toggleTodoDone(it)
            },
            wake = state::wakeTodo, snooze = {}, togglePin = state::toggleTodoPin,
            delete = { state.deleteTodos(listOf(it)) }, startEditing = state.todos::setEditing, edit = state.todos::edit,
            finishEditing = state::finishTodoEdit, enter = { false },
        )
        compose.setContent {
            val model by state.model.collectAsState()
            val todos by state.todos.snapshot.collectAsState()
            HoldMenuHost {
                ThreadList(model, rowActions, PaddingValues(), todos = todos, todoActions = todoActions)
            }
        }
        awaitTrue("inbox") { "t1" in state.model.value.summaries && state.model.value.lists[View.INBOX.key]?.loaded == true }
        for (text in if (bundled) listOf("milk #work", "eggs #work") else listOf("milk", "eggs")) {
            val id = state.todos.start()
            state.todos.edit(id, text)
            state.todos.setEditing(null)
        }
        awaitTrue("todos") { state.model.value.activeTodos.size == 2 }
        awaitTrue("labels") { state.model.value.labels.isNotEmpty() }
        settle()
        if (bundled) {
            awaitTrue("bundle row") { state.model.value.list.rows.any { it.key == bundleRowKey("Label_1") } }
            state.dispatch(ListEvent.Tap(bundleRowKey("Label_1")))
            settle()
        }
        val text = if (thread) "Plans t2" else "milk"
        // Frame by frame, so the row leaves before its swipe settles back.
        compose.mainClock.autoAdvance = false
        compose.onAllNodesWithText(text, substring = true)[0].performTouchInput { swipeLeft(startX = right - 10f, endX = left) }
        repeat(60) {
            compose.mainClock.advanceTimeByFrame()
            ShadowLooper.idleMainLooper()
        }
        compose.mainClock.autoAdvance = true
        settle()
        assertEquals(1, runs)
        state.undoLast()
        settle(40)
        assertEquals(1, runs)
        if (thread) {
            assertTrue(state.model.value.summaries["t2"]?.labelIds.orEmpty().contains("INBOX"))
        } else {
            assertEquals(TodoState.ACTIVE, state.todos.snapshot.value.todos.first { it.text.startsWith("milk") }.state)
        }
    }
}
