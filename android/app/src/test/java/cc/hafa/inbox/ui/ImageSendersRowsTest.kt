package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import cc.hafa.inbox.data.ImagePolicy
import cc.hafa.inbox.ui.theme.InboxTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Settings' list of senders whose images always show: when it shows, its order, and removing a sender. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h800dp", application = Application::class)
class ImageSendersRowsTest {
    @get:Rule
    val compose = createComposeRule()

    private fun show(policy: ImagePolicy, senders: Set<String>, removed: MutableList<String> = mutableListOf()) {
        compose.setContent {
            var shown by remember { mutableStateOf(senders) }
            InboxTheme(darkTheme = false) {
                Column {
                    ImageSendersRows(policy, shown) { sender ->
                        removed += sender
                        shown = shown - sender
                    }
                }
            }
        }
    }

    @Test
    fun listsTheSendersInOrderUnderTheHeading() {
        show(ImagePolicy.ASK, setOf("zoe@example.com", "alex@example.org"))
        compose.onNodeWithText("Always shown from").assertExists()
        val alex = compose.onNodeWithText("alex@example.org").fetchSemanticsNode().boundsInRoot.top
        val zoe = compose.onNodeWithText("zoe@example.com").fetchSemanticsNode().boundsInRoot.top
        assertTrue(alex < zoe)
    }

    @Test
    fun removingASenderStopsShowingIt() {
        val removed = mutableListOf<String>()
        show(ImagePolicy.ASK, setOf("zoe@example.com", "alex@example.org"), removed)
        compose.onNodeWithContentDescription("Stop always showing images from zoe@example.com").performClick()
        assertEquals(listOf("zoe@example.com"), removed)
        compose.onAllNodesWithText("zoe@example.com").assertCountEquals(0)
        compose.onNodeWithText("alex@example.org").assertExists()
    }

    @Test
    fun hiddenWithNoSenders() {
        show(ImagePolicy.ASK, emptySet())
        compose.onAllNodesWithText("Always shown from").assertCountEquals(0)
    }

    @Test
    fun hiddenWhenImagesAlwaysShow() {
        show(ImagePolicy.ALWAYS, setOf("alex@example.org"))
        compose.onAllNodesWithText("Always shown from").assertCountEquals(0)
        compose.onAllNodesWithText("alex@example.org").assertCountEquals(0)
    }
}
