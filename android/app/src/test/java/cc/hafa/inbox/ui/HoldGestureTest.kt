package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.hold.HOLD_MS
import cc.hafa.inbox.ui.theme.InboxTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** a hold owns the finger: it runs once the hold lasts, and letting go doesn't also tap what is under it. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h800dp", application = Application::class)
class HoldGestureTest {
    @get:Rule
    val compose = createComposeRule()

    private var taps = 0
    private var holds = mutableListOf<Offset?>()

    private fun show() {
        compose.setContent {
            InboxTheme(darkTheme = false) {
                val haptics = LocalHapticFeedback.current
                var placed by remember { mutableStateOf<LayoutCoordinates?>(null) }
                Box(
                    Modifier
                        .size(300.dp)
                        .onGloballyPositioned { placed = it }
                        .pointerInput(Unit) {
                            holdGestures(haptics, claim = false, onTap = null, onHold = {
                                holds += it
                                true
                            }, throughChildren = true) { placed }
                        },
                ) {
                    Box(Modifier.size(48.dp).testTag("avatar").clickable { taps++ })
                }
            }
        }
        compose.waitForIdle()
    }

    @Test
    fun aHoldOnARowsAvatarRunsWithoutTappingTheAvatar() {
        show()
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag("avatar").performTouchInput { down(center) }
        compose.mainClock.advanceTimeBy(HOLD_MS + 100)
        compose.onNodeWithTag("avatar").performTouchInput { up() }
        compose.mainClock.advanceTimeBy(100)
        assertEquals(1, holds.size)
        assertNotNull(holds.single())
        assertEquals(0, taps)
    }

    @Test
    fun aShortPressIsATapAndNoHold() {
        show()
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag("avatar").performTouchInput { down(center) }
        compose.mainClock.advanceTimeBy(HOLD_MS / 3)
        compose.onNodeWithTag("avatar").performTouchInput { up() }
        compose.mainClock.advanceTimeBy(HOLD_MS)
        assertEquals(0, holds.size)
        assertEquals(1, taps)
    }
}
