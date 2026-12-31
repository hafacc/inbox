package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.ui.theme.InboxTheme
import cc.hafa.inbox.ui.theme.paper
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * A new recovery phrase's two steps: the words with Continue, then, with the words hidden, two of
 * them typed back; a wrong word is pointed out on its field and Back shows the words again. Given
 * `-Pscreenshots=<folder>`, it saves recovery-words.png, recovery-check.png and recovery-error.png there.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-notnight-420dpi", application = Application::class)
class PhraseStepTest {
    @get:Rule
    val compose = createComposeRule()

    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")
    private val words = listOf("orbit", "maple", "canvas", "tundra", "velvet", "harbor", "quartz", "lantern")

    private fun askedPositions(): List<Int> = compose.onAllNodes(hasContentDescription("Word ", substring = true))
        .fetchSemanticsNodes()
        .map { node -> node.config[SemanticsProperties.ContentDescription].first().removePrefix("Word ").toInt() - 1 }

    private fun shows(text: String): Boolean = compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty()

    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun asksForTwoWordsOnTheirOwnStep() {
        var finished by mutableStateOf(false)
        compose.setContent {
            InboxTheme(darkTheme = false) {
                Column(
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.fillMaxSize().background(paper.page).padding(horizontal = 24.dp, vertical = 8.dp),
                ) {
                    PhraseStep(words.joinToString(" "), working = false, error = null, finishLabel = "Finish") { finished = true }
                }
            }
        }
        folder.mkdirs()
        assertTrue(shows("quartz"))
        assertTrue(askedPositions().isEmpty())
        captureScreenRoboImage(File(folder, "recovery-words.png").path)

        compose.onNodeWithText("Continue").performClick()
        compose.waitForIdle()
        assertFalse("the words show beside the check", shows("quartz"))
        val asked = askedPositions()
        assertTrue(asked.size == 2)
        captureScreenRoboImage(File(folder, "recovery-check.png").path)

        compose.onNodeWithContentDescription("Word ${asked[0] + 1}").performTextReplacement(words[asked[0]])
        compose.onNodeWithContentDescription("Word ${asked[1] + 1}").performTextReplacement("nope")
        compose.onNodeWithText("Finish").performClick()
        compose.waitForIdle()
        assertTrue(shows("That's not word ${asked[1] + 1}."))
        assertFalse(shows("That's not word ${asked[0] + 1}."))
        assertFalse(finished)
        captureScreenRoboImage(File(folder, "recovery-error.png").path)

        compose.onNodeWithText("Back").performClick()
        compose.waitForIdle()
        assertTrue("Back didn't show the words", shows("quartz"))
        compose.onNodeWithText("Continue").performClick()
        compose.waitForIdle()
        assertTrue("the same words aren't asked again", askedPositions() == asked)
        compose.onNodeWithContentDescription("Word ${asked[0] + 1}").performTextReplacement(words[asked[0]])
        compose.onNodeWithContentDescription("Word ${asked[1] + 1}").performTextReplacement(" ${words[asked[1]].uppercase()} ")
        compose.onNodeWithText("Finish").performClick()
        compose.waitForIdle()
        assertTrue(finished)
    }
}
