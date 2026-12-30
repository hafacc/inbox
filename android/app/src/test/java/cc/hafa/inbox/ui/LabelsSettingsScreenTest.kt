package cc.hafa.inbox.ui

import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.WorkManager
import cc.hafa.inbox.DEMO_ME
import cc.hafa.inbox.DemoGmail
import cc.hafa.inbox.InboxApplication
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.todo.Todo
import cc.hafa.inbox.mail.MailState
import cc.hafa.inbox.ui.theme.InboxTheme
import cc.hafa.screenshots.DEMO_OPTIONS
import cc.hafa.screenshots.DemoClockRunner
import cc.hafa.screenshots.NoNetwork
import cc.hafa.screenshots.OfflineApplication
import cc.hafa.screenshots.TextWebView
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.google.firebase.FirebaseApp
import com.google.firebase.firestore.FirebaseFirestore
import java.io.File
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowLooper

/**
 * Settings › Labels on the demo's labels: one list, a nested label under its parent, and the todo
 * tags that name no label among the top-level labels, dimmed, where their label would sort; a tap on a tag's row
 * turns it into the label's, and a tap on a label's name renames it in place. Given
 * `-Pscreenshots=<folder>`, it saves labels-settings.png, labels-rename.png and labels-sheet.png there.
 */
@RunWith(DemoClockRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", shadows = [TextWebView::class, OfflineApplication::class])
class LabelsSettingsScreenTest {
    @get:Rule(order = 0)
    val network = NoNetwork()

    @get:Rule(order = 1)
    val compose = createComposeRule()

    private val app: InboxApplication = ApplicationProvider.getApplicationContext()
    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")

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

    private fun mailState(): MailState {
        var clock = 0L
        return MailState(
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
    }

    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun listsEachLabelOnceWithItsTagsInPlace() {
        val state = mailState()
        awaitTrue("the labels load") { state.model.value.labelsLoaded && state.model.value.userLabels.isNotEmpty() }
        state.createLabel("Travel/Lisbon", null)
        val todos = listOf(
            Todo.new("a", "Buy seeds #garden", 0),
            Todo.new("b", "Book the ferry #porto", 0),
        )
        var opened by mutableStateOf<String?>(null)
        compose.setContent {
            InboxTheme(darkTheme = false) {
                val model by state.model.collectAsState()
                LabelsSettingsScreen(state, model.copy(todosOn = true, todos = todos), onBack = {}, onOpen = { opened = it })
                opened?.let(model.listLabelsById::get)?.let { label ->
                    LabelSettingsSheet(state, label, model.labelPrefs[label.id], inList = true, onDismiss = { opened = null })
                }
            }
        }
        awaitTrue("the nested label shows") { compose.onAllNodes(hasContentDescription("Travel/Lisbon")).fetchSemanticsNodes().isNotEmpty() }
        val described = compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.ContentDescription))
            .fetchSemanticsNodes()
            .flatMap { it.config[SemanticsProperties.ContentDescription] }
            .filter { it.startsWith("Tag ") || (it.startsWith("Travel") && it.endsWith(" settings")) }
        assertEquals(
            listOf("Tag garden, no label yet", "Tag porto, no label yet", "Travel settings", "Travel/Lisbon settings"),
            described,
        )
        folder.mkdirs()
        compose.onRoot().captureRoboImage(File(folder, "labels-settings.png").path)

        compose.onNodeWithContentDescription("Tag garden, no label yet").assertExists()
        compose.onAllNodes(hasText("Make label"))[0].performClick()
        awaitTrue("garden becomes a label") { state.model.value.userLabels.any { it.name == "garden" } }
        awaitTrue("its row turns into the label's") {
            compose.onAllNodes(hasContentDescription("garden settings")).fetchSemanticsNodes().isNotEmpty()
        }
        assertTrue(compose.onAllNodes(hasContentDescription("Tag garden, no label yet")).fetchSemanticsNodes().isEmpty())
        compose.onNodeWithText("New label").assertExists()

        // a name already used stays in its field, saying why; a new one renames the label and those under it.
        compose.onRoot().captureRoboImage(File(folder, "labels-rename-before.png").path)
        compose.onNodeWithContentDescription("Travel").performClick()
        compose.onNodeWithContentDescription("Name of Travel").performTextReplacement("Garden")
        compose.onNodeWithContentDescription("Name of Travel").performImeAction()
        awaitTrue("the name is refused") {
            compose.onAllNodes(hasText("There's already a label named garden")).fetchSemanticsNodes().isNotEmpty()
        }
        captureScreenRoboImage(File(folder, "labels-rename.png").path)
        compose.onNodeWithContentDescription("Name of Travel").performTextReplacement("Trips")
        compose.onNodeWithContentDescription("Name of Travel").performImeAction()
        awaitTrue("Travel is renamed") { state.model.value.userLabels.any { it.name == "Trips/Lisbon" } }
        assertTrue(compose.onAllNodes(hasContentDescription("Name of Travel")).fetchSemanticsNodes().isEmpty())

        // from the list, the sheet holds only what the row lacks.
        compose.onNodeWithContentDescription("Trips settings").performClick()
        awaitTrue("the sheet opens") { compose.onAllNodes(hasText("Nest under")).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(compose.onAllNodes(hasContentDescription("Label name")).fetchSemanticsNodes().isEmpty())
        assertTrue(compose.onAllNodes(hasText("Show in More")).fetchSemanticsNodes().isEmpty())
        captureScreenRoboImage(File(folder, "labels-sheet.png").path)
    }

    private companion object {
        const val ATTEMPTS = 200
        const val POLL_MS = 20L
    }
}
