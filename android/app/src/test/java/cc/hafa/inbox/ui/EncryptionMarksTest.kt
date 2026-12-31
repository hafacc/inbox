package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.compose.ComposeKind
import cc.hafa.inbox.core.compose.DraftContent
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.mail.ComposeSession
import cc.hafa.inbox.mail.RecipientField
import cc.hafa.inbox.pgp.EncryptionStatus
import cc.hafa.inbox.pgp.SendEncryption
import cc.hafa.inbox.pgp.composerEncryption
import cc.hafa.inbox.pgp.encryptionMark
import cc.hafa.inbox.pgp.warningText
import cc.hafa.inbox.ui.theme.InboxTheme
import cc.hafa.inbox.ui.theme.paper
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

private val ME_HAFA = Person("Sam Rivera", "sam@hafa.cc")
private val ME_GMAIL = Person("Sam Rivera", "sam@example.com")
private val ANA = Person("Ana Diaz", "ana@example.com")
private val BEN = Person("Ben Ito", "ben@example.com")

/**
 * The composer's top, its real From and To rows: Send keeps its label with a lock or a warning after
 * it, recipients carry marks, the locked phone's line offers Unlock, and an account without a key gets
 * "Set up encryption" in From; none of it shows while encryption is hidden from the account.
 * Given `-Pscreenshots=<folder>`, it saves android-composer-*.png there.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h360dp-notnight-420dpi", application = Application::class)
class EncryptionMarksTest {
    @get:Rule
    val compose = createComposeRule()

    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")
    private var setUp = 0

    private fun show(
        name: String?,
        from: Person,
        recipients: List<Person>,
        keys: Map<String, String?>,
        hasKey: Boolean = true,
        unlocked: Boolean = true,
        available: Boolean = true,
    ) {
        val session = ComposeSession(DraftContent(localId = "d1", from = from, to = recipients), ComposeKind.NEW)
        val status = when {
            !hasKey -> EncryptionStatus.OFF
            unlocked -> EncryptionStatus.UNLOCKED
            else -> EncryptionStatus.LOCKED
        }
        val state = composerEncryption(available, status, from.email, recipients, keys, hasKey)
        val mark = encryptionMark(state, sendPlain = false)
        compose.setContent {
            val typed = remember { mutableStateMapOf<RecipientField, String>() }
            val focus = remember { FocusRequester() }
            InboxTheme(darkTheme = false) {
                Column(Modifier.fillMaxSize().background(paper.card).padding(vertical = 8.dp)) {
                    Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth().padding(end = 8.dp)) {
                        SendButton(
                            "Send",
                            onSend = {},
                            onMore = {},
                            moreLabel = "Schedule send",
                            enabled = true,
                            mark = mark,
                            warning = warningText(state, sendPlain = false),
                        )
                    }
                    FromRow(session, listOf(ME_HAFA, ME_GMAIL), enabled = true, onSetUp = { setUp += 1 }.takeIf { state == SendEncryption.NoOwnKey })
                    RecipientRow(session, RecipientField.TO, "To", typed, emptyList(), keys, mark, focus)
                    EncryptionLine(state, sendPlain = false, onUnlock = {}, onSendUnencrypted = {}, onEncrypt = {})
                }
            }
        }
        compose.waitForIdle()
        if (name != null) capture(name)
    }

    private fun capture(name: String) {
        folder.mkdirs()
        compose.onRoot().captureRoboImage(File(folder, "android-$name.png").path)
    }

    @Test
    fun everyoneWithAKeyShowsLocks() {
        show("composer-encrypted", ME_HAFA, listOf(ANA, BEN), mapOf(ANA.email to "k1", BEN.email to "k2"))
        compose.onNodeWithContentDescription("Send, encrypted").assertExists()
        assertEquals(2, compose.onAllNodesWithContentDescription("Gets it encrypted").fetchSemanticsNodes().size)
        compose.onNodeWithText("Not encrypted", substring = true).assertDoesNotExist()
    }

    @Test
    fun someoneWithoutAKeyWarnsOnSendAndChips() {
        show("composer-missing-key", ME_HAFA, listOf(ANA, BEN), mapOf(ANA.email to "k1", BEN.email to null))
        compose.onNodeWithContentDescription("Send, not encrypted — Ben has no key").assertExists()
        compose.onNodeWithContentDescription("Has a key, but gets it unencrypted").assertExists()
        compose.onNodeWithContentDescription("No key, so this message isn't encrypted").assertExists()
        compose.onNodeWithText("Not encrypted", substring = true).assertDoesNotExist()
    }

    @Test
    fun noKeyOfItsOwnOffersSetUpInFrom() {
        show("composer-no-own-key", ME_HAFA, listOf(ANA), mapOf(ANA.email to "k1"), hasKey = false)
        compose.onNodeWithContentDescription("Send, not encrypted — encryption isn't set up").assertExists()
        compose.onNodeWithText("Not encrypted", substring = true).assertDoesNotExist()
        compose.onNodeWithText("Set up encryption").performClick()
        assertEquals(1, setUp)
    }

    @Test
    fun gmailFromShowsNoMarks() {
        show("composer-gmail-from", ME_GMAIL, listOf(ANA, BEN), mapOf(ANA.email to "k1", BEN.email to "k2"))
        compose.onNodeWithContentDescription("Send, encrypted").assertDoesNotExist()
        compose.onNodeWithContentDescription("Gets it encrypted").assertDoesNotExist()
        compose.onNodeWithText("Set up encryption").assertDoesNotExist()
    }

    @Test
    fun aLockedPhoneOffersUnlock() {
        show("composer-locked", ME_HAFA, listOf(ANA), mapOf(ANA.email to "k1"), unlocked = false)
        compose.onNodeWithContentDescription("Send, encrypted").assertExists()
        compose.onNodeWithText("Encrypted once you unlock this phone; Send asks").assertExists()
        compose.onNodeWithText("Unlock").assertExists()
        compose.onNodeWithText("Send without encryption").assertExists()
    }

    @Test
    fun noLocksWhileEncryptionIsHiddenFromTheAccount() {
        show(null, ME_HAFA, listOf(ANA, BEN), mapOf(ANA.email to "k1", BEN.email to "k2"), available = false)
        compose.onNodeWithContentDescription("Send").assertExists()
        compose.onNodeWithContentDescription("Send, encrypted").assertDoesNotExist()
        compose.onNodeWithContentDescription("Gets it encrypted").assertDoesNotExist()
    }

    @Test
    fun noWarningOrSetUpWhileEncryptionIsHiddenFromTheAccount() {
        show(null, ME_HAFA, listOf(ANA, BEN), mapOf(ANA.email to "k1", BEN.email to null), hasKey = false, available = false)
        compose.onNodeWithContentDescription("Send").assertExists()
        compose.onNodeWithContentDescription("Has a key, but gets it unencrypted").assertDoesNotExist()
        compose.onNodeWithText("Set up encryption").assertDoesNotExist()
    }

    @Test
    fun noLockedLineWhileEncryptionIsHiddenFromTheAccount() {
        show(null, ME_HAFA, listOf(ANA), mapOf(ANA.email to "k1"), unlocked = false, available = false)
        compose.onNodeWithContentDescription("Send").assertExists()
        compose.onNodeWithText("Encrypted once you unlock this phone; Send asks").assertDoesNotExist()
        compose.onNodeWithText("Unlock").assertDoesNotExist()
    }

    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun theFromPickerListsAddressesWithoutABadge() {
        show(null, ME_HAFA, listOf(ANA), mapOf(ANA.email to "k1"))
        compose.onNodeWithContentDescription("From: ${ME_HAFA.email}").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("hafa.cc").assertDoesNotExist()
        folder.mkdirs()
        captureScreenRoboImage(File(folder, "android-composer-from-picker.png").path)
    }
}
