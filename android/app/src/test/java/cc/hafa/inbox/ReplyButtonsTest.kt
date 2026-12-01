package cc.hafa.inbox

import android.content.Intent
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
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
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

private const val GROUP_THREAD = "t-group"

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

/**
 * The Reply, Reply all and Forward buttons at a thread's foot, in the real activity on made-up mail: they
 * share the row equally, its edges lined up with the message card's, at the usual and a doubled font size.
 * Given `-Pscreenshots=<folder>`, it saves reply-buttons.png and reply-buttons-large.png there.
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
    fun theButtonsFillTheCardsWidth() = checkButtons("reply-buttons")

    @Test
    fun theButtonsFitAtADoubledFontSize() {
        RuntimeEnvironment.setFontScale(2f)
        checkButtons("reply-buttons-large")
    }

    @OptIn(ExperimentalRoborazziApi::class)
    private fun checkButtons(name: String) {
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
            transport = DemoGmail(listOf(GROUP_THREAD_MAIL)),
            gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
        @Suppress("UNCHECKED_CAST")
        val session = InboxApplication::class.java.getDeclaredField("sessionState").apply { isAccessible = true }.get(app)
            as MutableStateFlow<MailState?>
        session.value = state
        awaitTrue("the inbox loads") { state.model.value.lists[View.INBOX.key]?.loaded == true }
        ActivityScenario.launch<MainActivity>(Intent(app, MainActivity::class.java)).use {
            compose.waitForIdle()
            compose.runOnIdle { state.open(GROUP_THREAD) }
            val shownBefore = TextWebView.shown
            awaitTrue("the message's body shows") {
                compose.waitForIdle()
                state.model.value.detail?.id == GROUP_THREAD && TextWebView.shown > shownBefore
            }
            compose.waitForIdle()
            val density = app.resources.displayMetrics.density
            val width = app.resources.displayMetrics.widthPixels.toFloat()
            val buttons = listOf("Reply", "Reply all", "Forward").map { label ->
                compose.onNodeWithText(label, useUnmergedTree = true).fetchSemanticsNode().let { node ->
                    generateSequence(node) { it.parent }.first { SemanticsActions.OnClick in it.config }.boundsInRoot
                }
            }
            // The message card sits 4 in from the screen's edges.
            assertEquals(4 * density, buttons.first().left, 1f)
            assertEquals(width - 4 * density, buttons.last().right, 1f)
            for (button in buttons) {
                assertEquals(buttons.first().width, button.width, 1f)
                assertEquals(buttons.first().height, button.height, 1f)
                assertTrue("at least 48 tall", button.height >= 48 * density - 1)
            }
            folder.mkdirs()
            captureScreenRoboImage(File(folder, "$name.png").path)
        }
    }

    private companion object {
        const val ATTEMPTS = 400
        const val POLL_MS = 25L
    }
}
