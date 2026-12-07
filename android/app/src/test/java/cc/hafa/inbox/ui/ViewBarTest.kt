package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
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
 * only while todos are on, and More and the search button do their own thing.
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
}
