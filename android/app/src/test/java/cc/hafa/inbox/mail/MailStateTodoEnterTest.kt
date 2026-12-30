package cc.hafa.inbox.mail

import android.app.Application
import cc.hafa.inbox.core.gmail.HttpResponse
import cc.hafa.inbox.core.gmail.HttpTransport
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.mail.View
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.util.UUID

/** enter in a todo starts the next one only while writing new todos; in an existing one it ends the edit. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class MailStateTodoEnterTest {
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
                FirebaseOptions.Builder()
                    .setApiKey("test-api-key")
                    .setApplicationId("1:1:android:1")
                    .setProjectId("test-project")
                    .build(),
            )
        }
    }

    private val thread =
        """{"id":"t1","historyId":"5","messages":[{"id":"m1","threadId":"t1","labelIds":["INBOX"],"historyId":"5",""" +
            """"internalDate":"1000","snippet":"hi","payload":{"mimeType":"text/plain","headers":[""" +
            """{"name":"From","value":"ana@example.com"},{"name":"Subject","value":"Plans"},""" +
            """{"name":"Message-ID","value":"<m1@x>"}],"body":{"size":2,"data":"aGk"}}}]}"""

    private val gmail = HttpTransport { _, url, _, _ ->
        when (url.substringAfter("/users/me").substringBefore("?")) {
            "/threads" -> HttpResponse(200, """{"threads":[{"id":"t1","historyId":"5"}]}""")
            "/threads/t1" -> HttpResponse(200, thread)
            "/profile" -> HttpResponse(200, """{"emailAddress":"me@example.com","historyId":"7"}""")
            else -> HttpResponse(200, "{}")
        }
    }

    private fun build(): MailState {
        var clock = 0L
        return MailState(
            context = context,
            uid = "todo-enter-test-${UUID.randomUUID()}",
            email = "me@example.com",
            tokens = Tokens,
            firestore = FirebaseFirestore.getInstance(),
            onPendingChanges = {},
            onNotificationDoneFailed = {},
            focusOn = MutableStateFlow(false),
            transport = gmail,
            gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
    }

    private fun awaitTrue(what: String, check: () -> Boolean) {
        repeat(ATTEMPTS) {
            ShadowLooper.idleMainLooper()
            if (check()) return
            Thread.sleep(POLL_MS)
        }
        error("never: $what")
    }

    // the account with the inbox loaded and todos on.
    private fun loaded(): MailState {
        val state = build()
        state.todos.setEnabled(true)
        awaitTrue("the inbox loads") { state.model.value.lists[View.INBOX.key]?.loaded == true }
        return state
    }

    private fun MailState.editingId(): String = requireNotNull(todos.snapshot.value.editingId)

    // the texts of the todos with any, the new one still empty left out.
    private fun MailState.todoTexts(): List<String> = todos.snapshot.value.todos.map { it.text }.filter { it.isNotBlank() }.sorted()

    @Test
    fun `enter in a new todo starts the next one, and in that one another`() {
        val state = loaded()
        state.newTodo()
        val first = state.editingId()
        state.todos.edit(first, "first")
        assertTrue("the first starts another", state.startsTodoAbove(first))
        assertTrue(state.newTodoAbove(first))
        val second = state.editingId()
        assertNotEquals(first, second)
        state.todos.edit(second, "second")
        assertTrue("the second starts another", state.startsTodoAbove(second))
        assertTrue(state.newTodoAbove(second))
        assertNotEquals(second, state.editingId())
        assertEquals(listOf("first", "second"), state.todoTexts())
    }

    @Test
    fun `enter in an existing todo opened to edit starts none`() {
        val state = loaded()
        state.newTodo()
        val written = state.editingId()
        state.todos.edit(written, "written")
        state.todos.setEditing(null)
        state.todos.setEditing(written)
        assertFalse("an existing one starts none", state.startsTodoAbove(written))
        assertFalse(state.newTodoAbove(written))
        assertEquals(written, state.editingId())
        assertEquals(listOf("written"), state.todoTexts())
    }

    private companion object {
        const val ATTEMPTS = 200
        const val POLL_MS = 25L
    }
}
