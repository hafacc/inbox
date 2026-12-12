package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import cc.hafa.inbox.core.mail.Mailbox
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.ui.theme.InboxTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The view bar: its tabs are a tab row with the current view's selected (More's for a view without
 * a tab), a tap on another tab picks its view and on the current one goes to the top, Todos shows
 * only while todos are on, More and the search button do their own thing, and a swipe along the tabs
 * pages to the neighboring view.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp", application = Application::class)
class ViewBarTest {
    @get:Rule
    val compose = createComposeRule()

    private val picked = mutableListOf<View>()
    private var tops = 0
    private var mores = 0
    private var searches = 0

    private fun show(current: View?, todosOn: Boolean = true) {
        compose.setContent {
            InboxTheme(darkTheme = false) {
                ViewBar(
                    current = current,
                    todosOn = todosOn,
                    settingsAlert = false,
                    onPick = { picked += it },
                    onTop = { tops++ },
                    onMore = { mores++ },
                    onSearch = { searches++ },
                )
            }
        }
    }

    private val tab = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)

    @Test
    fun theTabsAreATabRowWithTheCurrentViewSelected() {
        show(View.INBOX)
        assertEquals(5, compose.onAllNodes(tab).fetchSemanticsNodes().size)
        compose.onNodeWithText("Inbox").assertIsSelected()
        compose.onNodeWithText("Snoozed").assertIsNotSelected()
        compose.onNodeWithText("More").assertIsNotSelected()
    }

    @Test
    fun anotherTabPicksItsViewAndTheCurrentOneGoesToTheTop() {
        show(View.INBOX)
        compose.onNodeWithText("Snoozed").performClick()
        compose.onNodeWithText("Todos").performClick()
        compose.onNodeWithText("Inbox").performClick()
        assertEquals(listOf(View.Fixed(Mailbox.SNOOZED), View.Todos), picked)
        assertEquals(1, tops)
    }

    @Test
    fun todosHasATabOnlyWhileTodosAreOn() {
        show(View.INBOX, todosOn = false)
        compose.onNodeWithText("Todos").assertDoesNotExist()
        assertEquals(4, compose.onAllNodes(tab).fetchSemanticsNodes().size)
    }

    @Test
    fun aViewWithoutATabSelectsMoreAndMoreOpensTheSheet() {
        var current by mutableStateOf<View?>(View.Fixed(Mailbox.SENT))
        compose.setContent {
            InboxTheme(darkTheme = false) {
                ViewBar(current, todosOn = true, settingsAlert = false, onPick = { picked += it }, onTop = { tops++ }, onMore = { mores++ }, onSearch = {})
            }
        }
        compose.onNodeWithText("More").assertIsSelected()
        compose.onNodeWithText("Inbox").assertIsNotSelected()
        compose.onNodeWithText("More").performClick()
        assertEquals(1, mores)
        assertEquals(0, tops)
        current = null
        compose.onNodeWithText("More").assertIsSelected()
    }

    @Test
    fun theSearchButtonOpensSearch() {
        show(View.INBOX)
        compose.onNodeWithContentDescription("Search").performClick()
        assertEquals(1, searches)
    }

    // Drags along the bar from the [from] tab's center by [fraction] of the screen's width (negative is left).
    private fun swipeBar(from: String, fraction: Float, durationMillis: Long) {
        val width = compose.onRoot().fetchSemanticsNode().size.width
        compose.onNodeWithText(from).performTouchInput {
            swipe(start = center, end = center + Offset(width * fraction, 0f), durationMillis = durationMillis)
        }
    }

    @Test
    fun aLongSwipeLeftPicksTheNextViewAndRightThePreviousOne() {
        show(View.Fixed(Mailbox.SNOOZED))
        swipeBar("Snoozed", -0.45f, durationMillis = 1000)
        swipeBar("Snoozed", 0.45f, durationMillis = 1000)
        assertEquals(listOf(View.Todos, View.INBOX), picked)
        assertEquals(0, tops)
    }

    @Test
    fun aShortSlowSwipePicksNothingAndAShortFlickPages() {
        show(View.INBOX)
        swipeBar("Inbox", -0.15f, durationMillis = 1000)
        assertEquals(emptyList<View>(), picked)
        swipeBar("Inbox", -0.15f, durationMillis = 40)
        assertEquals(listOf(View.Fixed(Mailbox.SNOOZED)), picked)
    }

    @Test
    fun aSwipePastEitherEndOrFromAViewWithoutATabDoesNothing() {
        var current by mutableStateOf<View?>(View.INBOX)
        compose.setContent {
            InboxTheme(darkTheme = false) {
                ViewBar(current, todosOn = true, settingsAlert = false, onPick = { picked += it }, onTop = { tops++ }, onMore = { mores++ }, onSearch = {})
            }
        }
        swipeBar("Inbox", 0.45f, durationMillis = 1000)
        current = View.Fixed(Mailbox.DONE)
        swipeBar("Done", -0.45f, durationMillis = 1000)
        current = View.Fixed(Mailbox.SENT)
        swipeBar("Snoozed", -0.45f, durationMillis = 1000)
        assertEquals(emptyList<View>(), picked)
        assertEquals(0, tops)
        assertEquals(0, mores)
    }

    @Test
    fun theSwipeTargetIsOneStepAwayAndClampedAtTheEnds() {
        assertEquals(1, barSwipeTarget(current = 1, count = 4, offset = -100f, width = 400f))
        assertEquals(2, barSwipeTarget(current = 1, count = 4, offset = -140f, width = 400f))
        assertEquals(0, barSwipeTarget(current = 1, count = 4, offset = 140f, width = 400f))
        assertEquals(2, barSwipeTarget(current = 1, count = 4, offset = -10f, width = 400f, velocity = -900f))
        assertEquals(1, barSwipeTarget(current = 1, count = 4, offset = -10f, width = 400f, velocity = -700f))
        assertEquals(3, barSwipeTarget(current = 3, count = 4, offset = -400f, width = 400f))
        assertEquals(0, barSwipeTarget(current = 0, count = 4, offset = 400f, width = 400f))
    }
}
