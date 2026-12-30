package cc.hafa.inbox.mail

import android.app.Application
import androidx.compose.ui.text.TextRange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** the composer's body shows inline images as images, and hands them out as `![alt](cid:id)`. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class RichBodyImagesTest {
    @Test
    fun anImageShowsAsOneCharacterAndKeepsItsMarkdown() {
        val markdown = "see ![beach](cid:1@inbox) here\n*bold* `![x](cid:2@inbox)`"
        val body = RichBody(markdown, images = true)
        val text = body.state.annotatedString.text
        assertTrue(text, text.startsWith("see \uFFFD here"))
        assertFalse(text, text.contains("cid:1@inbox"))
        assertEquals(markdown, body.markdown)
        assertTrue(body.html, body.html.contains("<img src=\"cid:1@inbox\" alt=\"beach\">"))
    }

    @Test
    fun withoutImagesTheMarkdownShowsAsText() {
        val body = RichBody("![beach](cid:1@inbox)")
        assertEquals("![beach](cid:1@inbox)", body.state.annotatedString.text)
    }

    @Test
    fun imagesGoInAtTheCaretALineApiece() {
        val body = RichBody("hello world", images = true)
        body.state.selection = TextRange(5)
        body.insertImages(listOf("a" to "1@inbox", "b" to "2@inbox"))
        assertEquals("hello\n![a](cid:1@inbox)\n![b](cid:2@inbox)\n world", body.markdown)
        val text = body.state.annotatedString.text
        assertEquals(" world", text.substring(body.state.selection.min))
    }

    @Test
    fun imagesAtTheEndLeaveAnEmptyLineForTheCaret() {
        val body = RichBody("- item", images = true)
        body.state.selection = TextRange(body.state.annotatedString.text.length)
        body.insertImages(listOf("a" to "1@inbox"))
        assertEquals("- item\n![a](cid:1@inbox)\n", body.markdown)
        assertEquals(body.state.annotatedString.text.length, body.state.selection.min)
    }

    @Test
    fun linkingWordsBesideAnImageKeepsTheImage() {
        val body = RichBody("![a](cid:1@inbox) see this", images = true)
        body.state.selection = TextRange(2, 5)
        body.requestLink()
        body.saveLink("see", "https://example.com")
        assertEquals("![a](cid:1@inbox) [see](https://example.com) this", body.markdown)
        assertFalse(body.state.annotatedString.text.contains("cid:"))
    }
}
