package cc.hafa.inbox

import android.content.Intent
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.WorkManager
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.mail.MailState
import cc.hafa.screenshots.DEMO_OPTIONS
import cc.hafa.screenshots.DemoClockRunner
import cc.hafa.screenshots.NoNetwork
import cc.hafa.screenshots.OfflineApplication
import cc.hafa.screenshots.TextWebView
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.google.firebase.FirebaseApp
import com.google.firebase.firestore.FirebaseFirestore
import java.io.File
import java.util.TimeZone
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

private val PRIYA = Person("Priya Patel", "priya@example.org")
private val ALEX = Person("Alex Kim", "alex.kim@example.org")
private val MAYA = Person("Maya Chen", "maya.chen@example.com")

private const val LONG_THREAD = "t-long"

// Eleven read messages: the first, a fold of 7, then the last 3.
private val LONG_THREAD_MAIL = DemoThread(
    LONG_THREAD,
    "Spring offsite planning",
    emptyList(),
    listOf(
        "Here's a first pass at the agenda for the spring offsite.",
        "Could we move the workshops to the afternoon?",
        "Works for me. I'll ask the venue about lunch.",
        "The lake room is free on both days.",
        "Adding a short roadmap review at 09:00.",
        "Can someone own the travel sheet?",
        "I'll take travel. The sheet is in the shared folder.",
        "Updated the agenda with everyone's sessions.",
        "One more: we need a projector in the lake room.",
        "Projector booked. See you all there!",
        "Thanks all, this looks great.",
    ).mapIndexed { index, body ->
        val from = listOf(PRIYA, ALEX, DEMO_ME, MAYA)[index % 4]
        DemoMessage(from, listOf(DEMO_ME), demoTime(3L - index / 4, "%02d:%02d".format(8 + index % 4 * 3, 5 * index)), body)
    },
)

/**
 * A long thread's older read messages folded into one row, in the real activity on made-up mail: the row
 * is a button named for what it does, and a tap shows the messages in its place. Given `-Pscreenshots=<folder>`,
 * it saves older.png and older-shown.png there.
 */
@RunWith(DemoClockRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", shadows = [TextWebView::class, OfflineApplication::class])
class OlderMessagesTest {
    @get:Rule(order = 0)
    val network = NoNetwork()

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    private val app: InboxApplication = ApplicationProvider.getApplicationContext()
    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")
    private val gmail = DemoGmail(listOf(LONG_THREAD_MAIL))
    private val zoneBefore = TimeZone.getDefault()

    private object Tokens : TokenSource {
        override suspend fun get(): String = "demo-token"

        override fun invalidate() = Unit
    }

    @Before
    fun setUp() {
        TimeZone.setDefault(TimeZone.getTimeZone(DEMO_ZONE))
        if (!WorkManager.isInitialized()) WorkManager.initialize(app, Configuration.Builder().build())
    }

    @After
    fun tearDown() {
        TimeZone.setDefault(zoneBefore)
    }

    // A Firestore of the demo project that never goes online.
    private fun offlineFirestore(): FirebaseFirestore {
        val demo = FirebaseApp.getApps(app).firstOrNull { it.name == "demo" } ?: FirebaseApp.initializeApp(app, DEMO_OPTIONS, "demo")
        return FirebaseFirestore.getInstance(demo).also { it.disableNetwork() }
    }

    // Run the main thread's waiting work; Firestore's failed second start under Robolectric's threads is let go.
    private fun idleMain() {
        try {
            ShadowLooper.idleMainLooper()
        } catch (error: AssertionError) {
            if (error.message?.contains("Only one thread may be created in an AsyncQueue") != true) throw error
        }
    }

    private fun awaitTrue(what: String, check: () -> Boolean) {
        repeat(ATTEMPTS) {
            idleMain()
            if (check()) return
            Thread.sleep(POLL_MS)
        }
        error("never: $what")
    }

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(name: String) {
        folder.mkdirs()
        captureScreenRoboImage(File(folder, "$name.png").path)
    }

    @Test
    fun aLongThreadFoldsItsOlderMessagesUntilTapped() {
        var clock = 0L
        val state = MailState(
            context = app,
            uid = "demo-${UUID.randomUUID()}",
            email = DEMO_ME.email,
            tokens = Tokens,
            firestore = offlineFirestore(),
            onPendingChanges = {},
            onNotificationDoneFailed = {},
            focusOn = MutableStateFlow(false),
            transport = gmail,
            gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
        @Suppress("UNCHECKED_CAST")
        val session = InboxApplication::class.java.getDeclaredField("sessionState").apply { isAccessible = true }.get(app)
            as MutableStateFlow<MailState?>
        session.value = state
        awaitTrue("the inbox loads") { state.model.value.lists[View.INBOX.key]?.loaded == true }
        ActivityScenario.launch<MainActivity>(Intent(app, MainActivity::class.java)).use {
            compose.waitForIdle()
            compose.runOnIdle { state.open(LONG_THREAD) }
            val shownBefore = TextWebView.shown
            awaitTrue("the last message's body shows") {
                compose.waitForIdle()
                state.model.value.detail?.id == LONG_THREAD && TextWebView.shown > shownBefore
            }
            compose.waitForIdle()
            val older = compose.onNodeWithContentDescription("Show 7 older messages").assertHasClickAction()
            // As tall as a folded message's header.
            val header = compose.onNodeWithText("Here's a first pass at the agenda for the spring offsite.").fetchSemanticsNode()
            assertEquals(header.boundsInRoot.height, older.fetchSemanticsNode().boundsInRoot.height, 1f)
            compose.onNodeWithText("Could we move the workshops to the afternoon?").assertDoesNotExist()
            capture("older")

            compose.onNodeWithContentDescription("Show 7 older messages").performClick()
            compose.waitForIdle()
            assertEquals(0, compose.onAllNodesWithContentDescription("Show 7 older messages").fetchSemanticsNodes().size)
            compose.onNodeWithText("Could we move the workshops to the afternoon?").assertExists()
            capture("older-shown")
        }
    }

    private companion object {
        const val ATTEMPTS = 400
        const val POLL_MS = 25L
    }
}
