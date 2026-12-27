package cc.hafa.inbox.ui

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityNodeProvider
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
import cc.hafa.inbox.core.mail.safeHref
import cc.hafa.inbox.ui.theme.paper
import kotlin.math.abs

// Kept on the WebView as its tag, so a document loads only when it changes.
private class ShownMessage {
    var document: String? = null
    var showImages: Boolean = false
    var onLoaded: (() -> Unit)? = null
    var onZoom: ((Boolean) -> Unit)? = null
    var zoomed: Boolean = false
    // Device pixels per CSS pixel, as WebView last reported it; 0 until it zooms.
    var scale: Float = 0f
    // the smallest scale this document has shown: the density, or less for mail fitted to the width.
    var restScale: Float = Float.MAX_VALUE
}

// A scale this much past the one a body opens at counts as zoomed in.
private const val ZOOM_TOLERANCE = 1.01f

/** Whether a body drawn at [scale] (device pixels per CSS pixel) is zoomed in past its [restScale]. */
internal fun bodyZoomed(scale: Float, restScale: Float): Boolean = scale > restScale * ZOOM_TOLERANCE

/** which way a one-finger drag on a body goes, once it has moved past the touch slop. */
internal enum class DragAxis {
    /** sideways, panning the body's own wide or zoomed content. */
    SIDEWAYS,

    /** anything else, left to the list and the swipe between threads. */
    OTHER,
}

/**
 * the axis a drag that has moved ([dx], [dy]) pixels locks to, or null while it is within [slop]:
 * sideways when mostly sideways and the body can still pan that way ([canPan], given the direction
 * the content moves: positive toward its end), else [DragAxis.OTHER].
 */
internal fun dragAxis(dx: Float, dy: Float, slop: Float, canPan: (Int) -> Boolean): DragAxis? = when {
    abs(dx) <= slop && abs(dy) <= slop -> null
    abs(dx) > abs(dy) && canPan(if (dx < 0) 1 else -1) -> DragAxis.SIDEWAYS
    else -> DragAxis.OTHER
}

/**
 * A sanitized message document in a WebView: scripts, file and content access off; the network is
 * blocked unless [showImages], and then the document's CSP lets only images load, straight from the
 * sender. Links open in the browser; a long press on one opens the popup menu with its full address
 * on top, then Open, Copy link and Share, and TalkBack offers Copy link and Share among a link's
 * actions. Mail wider than the view opens scaled down to fit its width; two fingers pinch it bigger
 * or smaller, from the size it opens at up to WebView's limit, and a double tap puts it back.
 * A drag that starts mostly sideways on content wider than the view pans it, and the list around
 * it doesn't scroll until the finger lifts; one that starts mostly up or down scrolls the list.
 * [onLoaded] hears when a document first draws, [onZoom] whether it is zoomed in, each time that
 * changes.
 */
@Composable
fun MessageWebView(
    document: String,
    showImages: Boolean,
    modifier: Modifier = Modifier,
    onLoaded: (() -> Unit)? = null,
    onZoom: ((Boolean) -> Unit)? = null,
) {
    val menu = LocalLinkMenu.current
    val root = LocalView.current
    AndroidView(
        modifier = modifier.fillMaxWidth(),
        factory = { context ->
            LinkActionsWebView(context).apply {
                tag = ShownMessage()
                settings.javaScriptEnabled = false
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                settings.domStorageEnabled = false
                isVerticalScrollBarEnabled = false
                settings.setSupportZoom(true)
                settings.builtInZoomControls = true
                settings.displayZoomControls = false
                // the document's viewport (width=device-width, no initial scale) is read only with the wide
                // viewport on: mail that fits lays out at the view's width, 1:1, and overview mode opens
                // wider mail fitted to the width.
                settings.useWideViewPort = true
                settings.loadWithOverviewMode = true
                setBackgroundColor(Color.TRANSPARENT)
                webViewClient = object : WebViewClient() {
                    // As soon as the page first draws, not once every image has loaded.
                    override fun onPageCommitVisible(view: WebView, url: String?) {
                        (view.tag as ShownMessage).onLoaded?.invoke()
                    }

                    override fun onScaleChanged(view: WebView, oldScale: Float, newScale: Float) {
                        val shown = view.tag as ShownMessage
                        shown.scale = newScale
                        shown.restScale = minOf(shown.restScale, newScale)
                        val zoomed = bodyZoomed(newScale, shown.restScale)
                        if (zoomed != shown.zoomed) {
                            shown.zoomed = zoomed
                            shown.onZoom?.invoke(zoomed)
                        }
                    }

                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                        openLink(view.context, request.url)
                        return true
                    }
                }
                if (menu != null) holdLinks(menu, root)
            }
        },
        update = { view ->
            val shown = view.tag as ShownMessage
            shown.onLoaded = onLoaded
            shown.onZoom = onZoom
            view.settings.blockNetworkImage = !showImages
            view.settings.blockNetworkLoads = !showImages
            if (shown.document != document || shown.showImages != showImages) {
                shown.document = document
                shown.showImages = showImages
                shown.restScale = view.resources.displayMetrics.density
                view.loadDataWithBaseURL(null, document, "text/html", "utf-8", null)
            }
        },
        onRelease = WebView::destroy,
    )
}

/** Open [uri] in the app that takes it, the browser for a web page, its scheme in lower case; a toast says when no app can. */
internal fun openLink(context: Context, uri: Uri) {
    try {
        context.startActivity(Intent(Intent.ACTION_VIEW, uri.normalizeScheme()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
        Toast.makeText(context, "No app opens this link", Toast.LENGTH_SHORT).show()
    }
}

/** Open [href], a link in a todo or the composer, as [openLink] does, when it leads to a web or mail address ([safeHref]). */
internal fun openWebLink(context: Context, href: String) {
    val safe = safeHref(href)
    if (safe == null) {
        Toast.makeText(context, "This link can't be opened", Toast.LENGTH_SHORT).show()
    } else {
        openLink(context, safe.toUri())
    }
}

// A message's WebView whose links offer Copy link and Share to TalkBack, as a long press on one does by touch.
// Zoomed in, a double tap puts it back to the size it opened at. A drag locks to the axis it starts along.
private class LinkActionsWebView(context: Context) : WebView(context) {
    private var linkActions: LinkActionsProvider? = null
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    private var dragStart = Offset.Zero
    private var axis: DragAxis? = null
    private val unzoom = GestureDetector(
        context,
        object : GestureDetector.SimpleOnGestureListener() {
            override fun onDoubleTap(event: MotionEvent): Boolean {
                val shown = tag as? ShownMessage
                val zoomed = shown != null && shown.zoomed && shown.scale > 0f
                if (zoomed) zoomBy((shown.restScale / shown.scale).coerceIn(MIN_ZOOM_STEP, 1f))
                return zoomed
            }
        },
    )

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        // A second finger is a pinch: the list around the message mustn't scroll or page under it.
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                dragStart = Offset(event.x, event.y)
                axis = null
            }
            MotionEvent.ACTION_POINTER_DOWN -> parent?.requestDisallowInterceptTouchEvent(true)
            MotionEvent.ACTION_MOVE -> if (axis == null && event.pointerCount == 1) {
                axis = dragAxis(event.x - dragStart.x, event.y - dragStart.y, touchSlop, ::canScrollHorizontally)
                // decided before the list's own slop is passed, so a sideways pan keeps the finger to the end.
                if (axis == DragAxis.SIDEWAYS) parent?.requestDisallowInterceptTouchEvent(true)
            }
        }
        // The page still sees every touch, so a tap on a link keeps working.
        unzoom.onTouchEvent(event)
        return super.onTouchEvent(event)
    }

    override fun getAccessibilityNodeProvider(): AccessibilityNodeProvider? {
        val inner = super.getAccessibilityNodeProvider() ?: return null
        return linkActions?.takeIf { it.inner === inner }
            ?: LinkActionsProvider(inner) { id, url -> runLinkAction(context, id, url) }.also { linkActions = it }
    }
}

// run a link's popup menu action on [url].
private fun runLinkAction(context: Context, id: String, url: String) {
    when (id) {
        "open" -> openLink(context, url.toUri())
        "copy" -> context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("Link", url))
        "share" -> {
            val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
            try {
                context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (_: ActivityNotFoundException) {
                // Nothing on the device shares text.
            }
        }
    }
}

private val LINK_ITEMS = listOf(
    LinkMenuItem("open", "Open", Icons.AutoMirrored.Outlined.OpenInNew),
    LinkMenuItem("copy", "Copy link", Icons.Outlined.ContentCopy),
    LinkMenuItem("share", "Share", Icons.Outlined.Share),
)

// The smallest factor WebView.zoomBy takes.
private const val MIN_ZOOM_STEP = 0.01f

/** the popup menu of the link to [url] held at [finger] (root pixels): its full address on top, then Open, Copy link and Share. */
internal fun linkMenuSpec(context: Context, finger: Offset, url: String): LinkMenuSpec =
    LinkMenuSpec(at = finger, address = url, items = LINK_ITEMS, onPick = { item -> runLinkAction(context, item.id, url) })

/**
 * TalkBack's actions for the links to [urls], as a held link in an email offers them: Open (which
 * a tap on the link does by touch), Copy link and Share, each naming its link when there are several.
 */
internal fun linkAccessibilityActions(context: Context, urls: List<String>): List<CustomAccessibilityAction> =
    urls.distinct().flatMap { url ->
        val name = if (urls.distinct().size > 1) " ${url.removePrefix("https://").removePrefix("http://")}" else ""
        listOf("open" to "Open link", "copy" to "Copy link", "share" to "Share").map { (id, label) ->
            CustomAccessibilityAction("$label$name") {
                runLinkAction(context, id, url)
                true
            }
        }
    }

/**
 * a long press on a link opens [menu] at the finger. The message runs no JavaScript, so the link
 * comes from the WebView's own hit test; the finger's place is watched as it passes to the page.
 */
@SuppressLint("ClickableViewAccessibility")
private fun WebView.holdLinks(menu: LinkMenuState, root: View) {
    val rootOnScreen = IntArray(2)
    var finger = Offset.Zero
    val show = { url: String -> menu.show(linkMenuSpec(context, finger, url)) }
    setOnTouchListener { _, event ->
        if (event.actionMasked == MotionEvent.ACTION_DOWN || event.actionMasked == MotionEvent.ACTION_MOVE) {
            root.getLocationOnScreen(rootOnScreen)
            finger = Offset(event.rawX - rootOnScreen[0], event.rawY - rootOnScreen[1])
        }
        false
    }
    setOnLongClickListener {
        val hit = hitTestResult
        when (hit.type) {
            WebView.HitTestResult.SRC_ANCHOR_TYPE -> hit.extra?.let(show) != null
            WebView.HitTestResult.SRC_IMAGE_ANCHOR_TYPE -> {
                // A linked image's hit test names the image; the link comes back in a message.
                val reply = Handler(Looper.getMainLooper()) { message ->
                    message.data.getString("url")?.let(show)
                    true
                }
                requestFocusNodeHref(reply.obtainMessage())
                true
            }
            else -> false
        }
    }
}

/** The quiet "…" that shows or hides a quoted message, in threads and the composer. */
@Composable
fun QuoteToggle(open: Boolean, modifier: Modifier = Modifier, onToggle: () -> Unit) {
    val interactions = remember { MutableInteractionSource() }
    Box(
        contentAlignment = Alignment.CenterStart,
        modifier = modifier
            .size(48.dp)
            .clickable(interactionSource = interactions, indication = null, onClick = onToggle)
            .semantics { contentDescription = if (open) "Hide quoted text" else "Show quoted text" },
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .width(36.dp)
                .height(20.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(paper.muted)
                .indication(interactions, ripple()),
        ) {
            Text(
                "…",
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.Bold,
                color = paper.textSecondary,
                modifier = Modifier.padding(bottom = 4.dp),
            )
        }
    }
}
