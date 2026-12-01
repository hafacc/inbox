package cc.hafa.inbox.ui

import android.app.Application
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import cc.hafa.inbox.ui.theme.InboxTheme
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The sign-in screen with the app mark in light and dark; given `-Pscreenshots=<folder>`, it saves
 * sign-in-light.png and sign-in-dark.png there.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-420dpi", application = Application::class)
class SignInScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val folder = File(System.getProperty("inbox.screenshots") ?: "build/screenshots")

    private fun show(dark: Boolean) {
        compose.setContent {
            InboxTheme(darkTheme = dark) { SignInScreen(authManager = null) }
        }
        compose.onNodeWithText("Inbox").assertExists()
        folder.mkdirs()
        compose.onRoot().captureRoboImage(File(folder, "sign-in-${if (dark) "dark" else "light"}.png").path)
    }

    @Test
    fun showsTheMarkInLight() = show(dark = false)

    @Test
    fun showsTheMarkInDark() = show(dark = true)
}
