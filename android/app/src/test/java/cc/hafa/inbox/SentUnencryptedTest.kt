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
import cc.hafa.inbox.core.pgp.PLAIN_REASON_HEADER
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
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

private val PRIYA = Person("Priya Patel", "priya@example.org")

private const val PLAIN_THREAD = "t-plain"

// One message went encrypted, then two as is: once before encryption was set up, once to someone without a key.
private val PLAIN_THREAD_MAIL = DemoThread(
    PLAIN_THREAD,
    "Garden plans",
    emptyList(),
    listOf(
        DemoMessage(DEMO_ME, listOf(PRIYA), demoTime(2L, "18:40"), "The gate code is 4512.", encrypted = true),
        DemoMessage(
            DEMO_ME,
            listOf(PRIYA),
            demoTime(1L, "09:10"),
            "Shall we plant the tomatoes this weekend?",
            headers = listOf(PLAIN_REASON_HEADER to "no-own-key"),
        ),
        DemoMessage(PRIYA, listOf(DEMO_ME), demoTime(1L, "11:30"), "Yes! I'll bring the seedlings."),
        DemoMessage(
            DEMO_ME,
            listOf(PRIYA),
            demoTime(0L, "08:05"),
            "Great, see you Saturday at 10:00.",
            headers = listOf(PLAIN_REASON_HEADER to "missing-keys"),
        ),
    ),
)

/**
 * Mail the user sent encrypted, and as is though a recipient had a key, in the real activity on made-up mail: a folded
 * message shows a warning named for why, an open one says why in a line. Given `-Pscreenshots=<folder>`,
 * it saves android-thread-sent.png there.
 */
@RunWith(DemoClockRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", shadows = [TextWebView::class, OfflineApplication::class])
class SentUnencryptedTest {
    @get:Rule(order = 0)
    val network = NoNetwork()

    @get:Rule(order = 1)
    val compose = createEmptyComposeRule()

    private val app: InboxApplication = ApplicationProvider.getApplicationContext()
    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")
    private val gmail = DemoGmail(listOf(PLAIN_THREAD_MAIL))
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
    fun sentMailSaysWhyItWentUnencrypted() {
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
            compose.runOnIdle { state.open(PLAIN_THREAD) }
            val shownBefore = TextWebView.shown
            awaitTrue("the last message's body shows") {
                compose.waitForIdle()
                state.model.value.detail?.id == PLAIN_THREAD && TextWebView.shown > shownBefore
            }
            compose.waitForIdle()
            compose.onNodeWithContentDescription("Sent unencrypted — encryption wasn't set up").assertExists()
            compose.onNodeWithText("Sent unencrypted — not everyone had a key").assertExists()
            compose.onNodeWithContentDescription("Encrypted").assertExists()
            capture("android-thread-sent")
        }
    }

    private companion object {
        const val ATTEMPTS = 400
        const val POLL_MS = 25L
    }
}
