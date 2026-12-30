package cc.hafa.inbox

import android.content.Intent
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.WorkManager
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.mail.Mailbox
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
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

/**
 * The view bar in the whole app on the demo's mail: its tabs pick views and the current one goes to
 * the top, More's sheet lists the other views, labels, Focus, Settings and the account, search opens
 * at the bottom of the screen, and the large title scrolls away with the list while the round buttons
 * tuck away. Given `-Pscreenshots=<folder>`, it saves bar-*.png there.
 */
@RunWith(DemoClockRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", shadows = [TextWebView::class, OfflineApplication::class])
class ViewBarScreensTest {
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
            compose.waitForIdle()
            if (check()) return
            Thread.sleep(POLL_MS)
        }
        error("never: $what")
    }

    private fun tab(name: String): SemanticsMatcher = hasText(name) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)

    private val title = hasText("Inbox") and isHeading()

    private val completion = SemanticsMatcher("a completion") { it.config.getOrNull(SemanticsActions.OnClick)?.label == "Add to search" }

    @OptIn(ExperimentalRoborazziApi::class)
    private fun shot(name: String) {
        folder.mkdirs()
        captureScreenRoboImage(File(folder, "bar-$name.png").path)
    }

    private fun withApp(check: (MailState) -> Unit) {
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
            transport = DemoGmail(),
            gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
        @Suppress("UNCHECKED_CAST")
        val session = InboxApplication::class.java.getDeclaredField("sessionState").apply { isAccessible = true }.get(app)
            as MutableStateFlow<MailState?>
        session.value = state
        awaitTrue("the inbox loads") { state.model.value.lists[View.INBOX.key]?.loaded == true }
        ActivityScenario.launch<MainActivity>(Intent(app, MainActivity::class.java)).use {
            compose.waitForIdle()
            check(state)
        }
    }

    @Test
    fun theTabsPickViewsUnderTheirLargeTitle() = withApp { state ->
        compose.onNode(tab("Inbox")).assertIsSelected()
        compose.onNode(hasText("Inbox") and isHeading()).assertExists()
        shot("inbox-light")
        compose.onNode(tab("Snoozed")).performClick()
        awaitTrue("Snoozed shows") { state.model.value.view == View.Fixed(Mailbox.SNOOZED) }
        compose.onNode(tab("Snoozed")).assertIsSelected()
        compose.onNode(hasText("Snoozed") and isHeading()).assertExists()
        compose.onNode(tab("Inbox")).performClick()
        awaitTrue("the inbox shows again") { state.model.value.view == View.INBOX }
    }

    @Test
    @Config(qualifiers = "w411dp-h914dp-night-420dpi")
    fun theBarInDark() = withApp {
        compose.onNode(tab("Inbox")).assertIsSelected()
        shot("inbox-dark")
    }

    @Test
    fun scrollingTucksTheButtonsAwayAndTheCurrentTabGoesBackToTheTop() = withApp {
        compose.onNodeWithContentDescription("Compose").assertExists()
        compose.onAllNodes(hasScrollAction())[0].performTouchInput {
            // From the middle of the list, clear of the view bar over its bottom.
            swipeUp(startY = height * SWIPE_FROM, endY = height * SWIPE_TO)
        }
        awaitTrue("the title scrolls away") { compose.onAllNodes(title).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithContentDescription("Compose").assertDoesNotExist()
        compose.onNode(tab("Inbox")).assertExists()
        shot("scrolled")
        compose.onNode(tab("Inbox")).performClick()
        awaitTrue("the title is back") { compose.onAllNodes(title).fetchSemanticsNodes().isNotEmpty() }
    }

    @Test
    fun moreListsTheOtherViewsAndALabelMarksMore() = withApp { state ->
        compose.onNode(tab("More")).performClick()
        compose.waitForIdle()
        for (text in listOf("More views", "Sent", "Drafts", "Spam", "Labels", "Travel", "Focus", "Settings", "Sign out", DEMO_ME.email)) {
            val shown = compose.onAllNodes(hasText(text) or hasContentDescription(text, substring = true)).fetchSemanticsNodes()
            assertTrue("the sheet shows $text", shown.isNotEmpty())
        }
        shot("more-sheet")
        compose.onAllNodesWithText("Travel").onLast().performClick()
        awaitTrue("the label shows") { state.model.value.view == View.Label(TRAVEL) }
        awaitTrue("the sheet is gone") { compose.onAllNodes(hasText("More views")).fetchSemanticsNodes().isEmpty() }
        compose.onNode(tab("More")).assertIsSelected()
        compose.onNodeWithContentDescription("Label settings").assertExists()
        shot("label")
        // away from Settings › Labels, the label's sheet has its switches too.
        compose.onNodeWithContentDescription("Label settings").performClick()
        awaitTrue("the sheet has the menu switch") { compose.onAllNodes(hasText("Show in More")).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(compose.onAllNodes(hasText("Bundle in inbox")).fetchSemanticsNodes().isNotEmpty())
        shot("label-settings")
    }

    @Test
    fun settingsGrowsOutOfMoreAndBackReturnsToTheList() = withApp { state ->
        compose.onNode(tab("More")).performClick()
        compose.waitForIdle()
        compose.onAllNodesWithText("Settings").onLast().performClick()
        awaitTrue("Settings shows") { compose.onAllNodesWithText("Signature").fetchSemanticsNodes().isNotEmpty() }
        awaitTrue("the sheet is gone") { compose.onAllNodes(hasText("More views")).fetchSemanticsNodes().isEmpty() }
        compose.onNode(tab("More")).assertDoesNotExist()
        shot("settings")
        compose.onNodeWithContentDescription("Back").performClick()
        awaitTrue("the list is back") { compose.onAllNodes(tab("Inbox")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(tab("Inbox")).assertIsSelected()
        assertTrue("the inbox shows", state.model.value.view == View.INBOX)
    }

    @Test
    fun searchOpensAtTheBottomWithItsCompletionsAboveIt() = withApp {
        compose.onNodeWithContentDescription("Search").performClick()
        compose.waitForIdle()
        compose.onNode(tab("Inbox")).assertDoesNotExist()
        val field = compose.onNode(hasSetTextAction())
        field.performTextInput("from:")
        compose.mainClock.advanceTimeBy(SUGGEST_WAIT_MS)
        compose.waitForIdle()
        val height = app.resources.displayMetrics.heightPixels
        val fieldBounds = field.fetchSemanticsNode().boundsInRoot
        assertTrue("the field is at the bottom: ${fieldBounds.bottom} of $height", fieldBounds.bottom > height * BOTTOM_SHARE)
        val completions = compose.onAllNodes(completion).fetchSemanticsNodes()
        assertTrue("completions show", completions.isNotEmpty())
        assertTrue("completions sit above the field", completions.all { it.boundsInRoot.bottom <= fieldBounds.top })
        shot("search")
    }

    private companion object {
        const val ATTEMPTS = 400
        const val POLL_MS = 25L
        const val SUGGEST_WAIT_MS = 400L
        const val BOTTOM_SHARE = 0.85f
        const val SWIPE_FROM = 0.6f
        const val SWIPE_TO = 0.05f
    }
}
