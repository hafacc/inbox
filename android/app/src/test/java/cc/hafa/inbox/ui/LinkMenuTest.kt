package cc.hafa.inbox.ui

import android.app.Application
import android.content.ClipboardManager
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import cc.hafa.inbox.mail.RichBody
import cc.hafa.inbox.ui.theme.InboxTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** a held link's popup menu at the finger: its full address on top, then Open, Copy link and Share (Open, Edit and Remove link in the composer). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h800dp", application = Application::class)
class LinkMenuTest {
    @get:Rule
    val compose = createComposeRule()

    private val menu = LinkMenuState()

    @Test
    fun aHeldLinksMenuShowsItsAddressOnTopThenOpenCopyAndShare() {
        val context = ApplicationProvider.getApplicationContext<Application>()
        compose.setContent {
            InboxTheme(darkTheme = false) { LinkMenuHost(menu) {} }
        }
        compose.runOnIdle { menu.show(linkMenuSpec(context, Offset(40f, 40f), "https://example.com/a")) }
        compose.waitForIdle()
        val shown = requireNotNull(menu.spec)
        assertEquals("https://example.com/a", shown.address)
        assertEquals(listOf("Open", "Copy link", "Share"), shown.items.map { it.label })
        val tops = listOf("https://example.com/a", "Open", "Copy link", "Share").map { compose.onNodeWithText(it).fetchSemanticsNode().boundsInRoot.top }
        assertEquals(tops.sorted(), tops)
        compose.onNodeWithText("Copy link").performClick()
        compose.waitForIdle()
        assertNull(menu.spec)
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        assertEquals("https://example.com/a", clipboard.primaryClip?.getItemAt(0)?.text?.toString())
    }

    @Test
    fun aHeldLinkInTheComposerShowsItsAddressThenOpenEditAndRemove() {
        val context = ApplicationProvider.getApplicationContext<Application>()
        val body = RichBody("See [the plan](https://example.com/plan)")
        val spec = composerLinkMenu(context, Offset(40f, 40f), body, body.links.single())
        assertEquals("https://example.com/plan", spec.address)
        assertEquals(listOf("Open", "Edit", "Remove link"), spec.items.map { it.label })
    }

    @Test
    fun aTapAwayClosesItWithoutPicking() {
        var picked = 0
        compose.setContent {
            InboxTheme(darkTheme = false) { LinkMenuHost(menu) {} }
        }
        compose.runOnIdle {
            menu.show(LinkMenuSpec(Offset(40f, 40f), "https://example.com", listOf(LinkMenuItem("open", "Open", Icons.Outlined.Info)), { picked++ }))
        }
        compose.onNodeWithText("Open").assertExists()
        compose.runOnIdle { menu.close() }
        compose.onNodeWithText("Open").assertDoesNotExist()
        assertEquals(0, picked)
    }
}
