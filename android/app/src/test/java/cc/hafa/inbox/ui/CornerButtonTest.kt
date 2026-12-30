package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.hold.CornerSide
import cc.hafa.inbox.ui.theme.InboxTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** a round corner button: a tap, and a drag down then across to the other corner, where it comes to rest. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h800dp", application = Application::class)
class CornerButtonTest {
    @get:Rule
    val compose = createComposeRule()

    private var side = CornerSide.RIGHT

    private fun show(onTap: () -> Unit = {}) {
        compose.setContent {
            var shownSide by remember { mutableStateOf(side) }
            InboxTheme(darkTheme = false) {
                CompositionLocalProvider(
                    LocalCornerPlacement provides CornerPlacement(shownSide) {
                        side = it
                        shownSide = it
                    },
                ) {
                    Box(Modifier.fillMaxSize()) {
                        CornerButton(
                            label = "Compose",
                            icon = Icons.Outlined.Edit,
                            onTap = onTap,
                            modifier = Modifier.align(cornerAlignment(shownSide)).padding(16.dp),
                        )
                    }
                }
            }
        }
    }

    @Test
    fun aTapOnComposeComposes() {
        var taps = 0
        show(onTap = { taps += 1 })
        compose.onNodeWithContentDescription("Compose").performClick()
        compose.waitForIdle()
        assertEquals(1, taps)
    }

    @Test
    fun aSlideUpNeitherTapsNorMovesIt() {
        var taps = 0
        show(onTap = { taps += 1 })
        compose.onNodeWithContentDescription("Compose").performTouchInput {
            down(center)
            moveBy(Offset(0f, -80.dp.toPx()))
            up()
        }
        compose.waitForIdle()
        assertEquals(0, taps)
        assertEquals(CornerSide.RIGHT, side)
    }

    @Test
    fun draggingDownLiftsTheButtonAndLettingGoOnTheLeftMovesItThere() {
        var taps = 0
        show(onTap = { taps += 1 })
        val button = compose.onNodeWithContentDescription("Compose")
        val rightEdge = button.fetchSemanticsNode().boundsInRoot.right
        button.performTouchInput {
            down(center)
            moveBy(Offset(0f, 30.dp.toPx()))
            moveBy(Offset(-300.dp.toPx(), 0f))
            up()
        }
        compose.waitForIdle()
        assertEquals(CornerSide.LEFT, side)
        assertEquals(0, taps)
        val left = compose.onNodeWithContentDescription("Compose").fetchSemanticsNode().boundsInRoot
        assertTrue("$left vs $rightEdge", left.right < rightEdge / 2)
    }

    @Test
    fun lettingGoSnapsTheButtonIntoTheCornerItLandsIn() {
        show()
        val button = compose.onNodeWithContentDescription("Compose")
        val width = compose.onRoot().fetchSemanticsNode().boundsInRoot.width
        button.performTouchInput {
            down(center)
            moveBy(Offset(0f, 30.dp.toPx()))
            moveBy(Offset(-220.dp.toPx(), 0f))
            up()
        }
        compose.waitForIdle()
        assertEquals(CornerSide.LEFT, side)
        // At rest in the left corner, its 16 dp margin from the edge, wherever the finger let go.
        val bounds = compose.onNodeWithContentDescription("Compose").fetchSemanticsNode().boundsInRoot
        val margin = with(compose.density) { 16.dp.toPx() }
        assertEquals(margin, bounds.left, 1f)
        assertTrue("$bounds in $width", bounds.right < width / 2)
    }
}
