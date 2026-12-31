package cc.hafa.inbox.ui

import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.WorkManager
import cc.hafa.inbox.DEMO_ME
import cc.hafa.inbox.DemoGmail
import cc.hafa.inbox.InboxApplication
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.mail.MailState
import cc.hafa.inbox.ui.theme.InboxTheme
import cc.hafa.screenshots.DEMO_OPTIONS
import cc.hafa.screenshots.DemoClockRunner
import cc.hafa.screenshots.NoNetwork
import cc.hafa.screenshots.OfflineApplication
import cc.hafa.screenshots.TextWebView
import com.google.firebase.FirebaseApp
import com.google.firebase.firestore.FirebaseFirestore
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

/** Settings lists Encryption only while encryption is shown to the account (for now, admins). */
@RunWith(DemoClockRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", shadows = [TextWebView::class, OfflineApplication::class])
class SettingsEncryptionGateTest {
    @get:Rule(order = 0)
    val network = NoNetwork()

    @get:Rule(order = 1)
    val compose = createComposeRule()

    private val app: InboxApplication = ApplicationProvider.getApplicationContext()

    private object Tokens : TokenSource {
        override suspend fun get(): String = "demo-token"

        override fun invalidate() = Unit
    }

    // before the compose rule starts its activity, whose first idle runs the app's sign-out cleanup.
    init {
        if (!WorkManager.isInitialized()) WorkManager.initialize(app, Configuration.Builder().build())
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
            compose.waitForIdle()
            if (check()) return
            Thread.sleep(POLL_MS)
        }
        error("never: $what")
    }

    private fun encryptionRowShown(): Boolean = compose.onAllNodes(hasText("Encryption")).fetchSemanticsNodes().isNotEmpty()

    @Test
    fun encryptionShowsOnlyWhileAvailable() {
        var clock = 0L
        val available = MutableStateFlow<Boolean?>(false)
        val state = MailState(
            context = app,
            uid = "demo-${UUID.randomUUID()}",
            email = DEMO_ME.email,
            tokens = Tokens,
            firestore = offlineFirestore(),
            onPendingChanges = {},
            onNotificationDoneFailed = {},
            focusOn = MutableStateFlow(false),
            transport = DemoGmail(),
            gate = RateGate(now = { clock }, sleep = { clock += it }),
            encryptionAvailable = available,
        )
        compose.setContent {
            InboxTheme(darkTheme = false) {
                SettingsScreen(
                    sending = state.sending,
                    email = DEMO_ME.email,
                    onBack = {},
                    onSignOut = {},
                    onDeleteAccount = {},
                    onAddress = {},
                    onSignature = {},
                    onFilters = {},
                    onEncryption = {},
                    onLabels = {},
                    addressAlert = false,
                    savedMail = state.savedMail,
                    savedMailBytes = state::savedMailBytes,
                )
            }
        }
        awaitTrue("settings show") { compose.onAllNodes(hasText("Filters")).fetchSemanticsNodes().isNotEmpty() }
        assertFalse(encryptionRowShown())
        available.value = true
        awaitTrue("Encryption shows") { encryptionRowShown() }
    }

    private companion object {
        const val ATTEMPTS = 200
        const val POLL_MS = 20L
    }
}
