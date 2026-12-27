package cc.hafa.inbox

import android.content.Intent
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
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
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

private const val GROUP_THREAD = "t-group"
private const val SOLO_THREAD = "t-solo"

// Sent to the user and one more person, so the last message offers Reply all.
private val GROUP_THREAD_MAIL = DemoThread(
    GROUP_THREAD,
    "Book club on Thursday",
    emptyList(),
    listOf(
        DemoMessage(
            Person("Priya Patel", "priya@example.org"),
            listOf(DEMO_ME, Person("Alex Kim", "alex.kim@example.org")),
            demoTime(0L, "08:52"),
            "Shall we meet at 19:00? Bring a snack to share.",
        ),
    ),
)

// sent to the user alone, so it offers no Reply all.
private val SOLO_THREAD_MAIL = DemoThread(
    SOLO_THREAD,
    "Your parcel",
    emptyList(),
    listOf(DemoMessage(Person("Sam Lee", "sam@example.org"), listOf(DEMO_ME), demoTime(0L, "08:40"), "It's at the front desk.")),
)

/**
 * an open thread's answers, in the real activity on made-up mail: Reply is the round corner button over the
 * action bar, with small Reply all (only when the last message reached someone else too) and Forward stacked
 * above it, and no reply row at the thread's end. Given `-Pscreenshots=<folder>`, it saves reply-buttons.png there.
 */
@RunWith(DemoClockRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", shadows = [TextWebView::class, OfflineApplication::class])
class ReplyButtonsTest {
    @get:Rule(order = 0)
    val network = NoNetwork()

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    private val app: InboxApplication = ApplicationProvider.getApplicationContext()
    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")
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

    private fun offlineFirestore(): FirebaseFirestore {
        val demo = FirebaseApp.getApps(app).firstOrNull { it.name == "demo" } ?: FirebaseApp.initializeApp(app, DEMO_OPTIONS, "demo")
        return FirebaseFirestore.getInstance(demo).also { it.disableNetwork() }
    }

    // Firestore's failed second start under Robolectric's threads is let go.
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

    @Test
    fun replyIsTheCornerButtonWithReplyAllAndForwardAboveIt() = checkButtons(GROUP_THREAD, replyAll = true)

    @Test
    fun aThreadToTheUserAloneOffersNoReplyAll() = checkButtons(SOLO_THREAD, replyAll = false)

    @OptIn(ExperimentalRoborazziApi::class)
    private fun checkButtons(thread: String, replyAll: Boolean) {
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
            transport = DemoGmail(listOf(GROUP_THREAD_MAIL, SOLO_THREAD_MAIL)),
            gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
        @Suppress("UNCHECKED_CAST")
        val session = InboxApplication::class.java.getDeclaredField("sessionState").apply { isAccessible = true }.get(app)
            as MutableStateFlow<MailState?>
        session.value = state
        awaitTrue("the inbox loads") { state.model.value.lists[View.INBOX.key]?.loaded == true }
        ActivityScenario.launch<MainActivity>(Intent(app, MainActivity::class.java)).use {
            compose.waitForIdle()
            compose.runOnIdle { state.open(thread) }
            val shownBefore = TextWebView.shown
            awaitTrue("the message's body shows") {
                compose.waitForIdle()
                state.model.value.detail?.id == thread && TextWebView.shown > shownBefore
            }
            compose.waitForIdle()
            val density = app.resources.displayMetrics.density
            val width = app.resources.displayMetrics.widthPixels.toFloat()
            compose.onNodeWithText("Reply", useUnmergedTree = true).assertDoesNotExist()
            val labels = if (replyAll) listOf("Forward", "Reply all", "Reply") else listOf("Forward", "Reply")
            val buttons = labels.map { compose.onNodeWithContentDescription(it).fetchSemanticsNode().boundsInRoot }
            if (!replyAll) compose.onNodeWithContentDescription("Reply all").assertDoesNotExist()
            val reply = buttons.last()
            // reply sits in Compose's corner: 16 in from the right edge, 56 across, above the action bar.
            assertEquals(width - 16 * density, reply.right, 1f)
            assertEquals(56 * density, reply.width, 1f)
            assertTrue("above the action bar", reply.bottom < compose.onNodeWithContentDescription("Done").fetchSemanticsNode().boundsInRoot.top)
            // the small buttons stack upward over it, each a 48 square centered on it.
            for ((upper, lower) in buttons.zipWithNext()) assertTrue("stacked", upper.bottom <= lower.top + 1)
            for (small in buttons.dropLast(1)) {
                assertEquals(48 * density, small.width, 1f)
                assertEquals(reply.center.x, small.center.x, 1f)
            }
            folder.mkdirs()
            if (replyAll) captureScreenRoboImage(File(folder, "reply-buttons.png").path)
        }
    }

    private companion object {
        const val ATTEMPTS = 400
        const val POLL_MS = 25L
    }
}
