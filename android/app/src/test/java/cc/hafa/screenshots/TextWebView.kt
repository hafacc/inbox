package cc.hafa.screenshots

import android.graphics.Canvas
import android.graphics.Color
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.view.View
import android.webkit.WebView
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import org.robolectric.shadows.ShadowWebView
import org.robolectric.util.reflector.Direct
import org.robolectric.util.reflector.ForType
import org.robolectric.util.reflector.Reflector.reflector

/**
 * A WebView that draws a plain message's text the way the message view's style sets it (14px on 22px lines in the
 * body's color), since Robolectric's WebView draws nothing. Only for the demo's text-only mail.
 */
@Implements(WebView::class)
class TextWebView : ShadowWebView() {
    @RealObject
    private lateinit var view: WebView

    private var text = ""
    private var color = Color.BLACK
    private var layout: StaticLayout? = null

    /** Keep the document's text and color, and report it drawn as the app's WebViewClient expects. */
    @Implementation
    override fun loadDataWithBaseURL(baseUrl: String?, data: String?, mimeType: String?, encoding: String?, historyUrl: String?) {
        super.loadDataWithBaseURL(baseUrl, data, mimeType, encoding, historyUrl)
        val document = data.orEmpty()
        text = bodyText(document)
        color = BODY_COLOR.find(document)?.groupValues?.get(1)?.let(Color::parseColor) ?: Color.BLACK
        layout = null
        view.setWillNotDraw(false)
        view.requestLayout()
        view.post {
            webViewClient?.onPageCommitVisible(view, null)
            view.invalidate()
            shown++
        }
    }

    /** As wide as offered, as tall as the text. */
    @Implementation
    protected fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = View.MeasureSpec.getSize(widthMeasureSpec)
        val height = layoutFor(width).height + 2 * padding()
        SET_MEASURED.invoke(view, width, height)
    }

    /** Take the frame as a plain view does; a real WebView hands it to its engine, which Robolectric hasn't. */
    @Implementation
    protected fun setFrame(left: Int, top: Int, right: Int, bottom: Int): Boolean =
        reflector(PlainView::class.java, view).setFrame(left, top, right, bottom)

    /** The text, below the plain body's top padding. */
    @Implementation
    protected fun onDraw(canvas: Canvas) {
        val textLayout = layout ?: return
        canvas.save()
        canvas.translate(0f, padding().toFloat())
        textLayout.draw(canvas)
        canvas.restore()
    }

    private fun density() = view.resources.displayMetrics.density

    private fun padding() = (PADDING_DP * density()).toInt()

    private fun layoutFor(width: Int): StaticLayout {
        layout?.takeIf { it.width == width }?.let { return it }
        val paint = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply {
            textSize = TEXT_DP * density()
            color = this@TextWebView.color
        }
        val extra = LINE_DP * density() - paint.fontSpacing
        return StaticLayout.Builder.obtain(text, 0, text.length, paint, width.coerceAtLeast(1))
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setLineSpacing(extra, 1f)
            .setIncludePad(false)
            .build()
            .also { layout = it }
    }

    // View's own setFrame, past WebView's.
    @ForType(View::class)
    private interface PlainView {
        @Direct
        fun setFrame(left: Int, top: Int, right: Int, bottom: Int): Boolean
    }

    /** How many documents have been shown, for waiting on a body. */
    companion object {
        /** Documents loaded and reported drawn since the test started. */
        @JvmStatic
        var shown = 0
            private set

        private const val TEXT_DP = 14f
        private const val LINE_DP = 22f
        private const val PADDING_DP = 2f
        private val BODY_COLOR = Regex("""body\{color:(#[0-9a-fA-F]{6})""")
        private val SET_MEASURED = View::class.java.getDeclaredMethod("setMeasuredDimension", Int::class.java, Int::class.java)
            .apply { isAccessible = true }

        // The body's text with its line breaks, for the demo's plain mail.
        private fun bodyText(document: String): String = document
            .substringAfter("<body>")
            .substringBefore("</body>")
            .replace(Regex("<br\\s*/?>"), "\n")
            .replace(Regex("<[^>]+>"), "")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&#x27;", "'")
            .replace("&apos;", "'")
            .replace("&amp;", "&")
            .trim()
    }
}
