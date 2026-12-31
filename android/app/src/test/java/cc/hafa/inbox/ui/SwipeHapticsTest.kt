package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.TouchInjectionScope
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.mail.SwipeSide
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** A row swipe ticks once each time the finger crosses the line where letting go acts, and once more when it acts. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h800dp", application = Application::class)
class SwipeHapticsTest {
    @get:Rule
    val compose = createComposeRule()

    private val haptics = mutableListOf<HapticFeedbackType>()
    private val swipes = mutableListOf<SwipeSide>()

    private fun show() {
        // Each swipe changes what is under the row, as an action that changes the thread does.
        val actions = mutableIntStateOf(0)
        compose.setContent {
            val recorder = object : HapticFeedback {
                override fun performHapticFeedback(hapticFeedbackType: HapticFeedbackType) {
                    haptics += hapticFeedbackType
                }
            }
            CompositionLocalProvider(LocalHapticFeedback provides recorder) {
                SwipeFrame(
                    under = actions.intValue,
                    startEnabled = true,
                    endEnabled = true,
                    onSwipe = { side ->
                        swipes += side
                        actions.intValue++
                    },
                    background = { _, _ -> },
                ) {
                    Box(Modifier.fillMaxWidth().height(72.dp).testTag("row"))
                }
            }
        }
    }

    /** Moves the finger [distance] sideways in small slow steps, so letting go after acts by where the row is. */
    private fun TouchInjectionScope.slide(distance: Float) {
        val steps = 20
        repeat(steps) { moveBy(Offset(distance / steps, 0f), delayMillis = 16) }
    }

    @Test
    fun wigglingAcrossTheLineTicksOncePerCrossing() {
        show()
        compose.onNodeWithTag("row").performTouchInput {
            val line = width * 0.4f
            down(Offset(width * 0.1f, centerY))
            slide(line * 1.6f)
            slide(-line * 0.6f)
            slide(line * 0.6f)
            slide(-line * 0.6f)
            slide(line * 0.6f)
            // Held still, so letting go is not a fling.
            repeat(10) { moveBy(Offset.Zero, delayMillis = 50) }
            up()
        }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(2_000)
        compose.waitForIdle()
        assertEquals(List(5) { HapticFeedbackType.GestureThresholdActivate } + HapticFeedbackType.Confirm, haptics)
        assertEquals(listOf(SwipeSide.START), swipes)
    }

    @Test
    fun aLeftwardSwipeTicksOnceAndActsOnce() {
        show()
        compose.onNodeWithTag("row").performTouchInput { swipeLeft(startX = right - 10f, endX = left + 10f, durationMillis = 600) }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(2_000)
        compose.waitForIdle()
        assertEquals(listOf(HapticFeedbackType.GestureThresholdActivate, HapticFeedbackType.Confirm), haptics)
        assertEquals(listOf(SwipeSide.END), swipes)
    }

    @Test
    fun aShortFlingActsWithoutTickingAsTheRowFliesOff() {
        show()
        compose.onNodeWithTag("row").performTouchInput { swipeRight(startX = width * 0.1f, endX = width * 0.3f, durationMillis = 60) }
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(2_000)
        compose.waitForIdle()
        assertEquals(listOf(HapticFeedbackType.Confirm), haptics)
        assertEquals(listOf(SwipeSide.START), swipes)
    }
}
