package cc.hafa.inbox.ui

import androidx.compose.animation.core.Transition
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.statusBars
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.util.lerp
import cc.hafa.inbox.ui.theme.paper

/** how long a sheet takes to grow into the page it opens. */
internal const val GROW_MS = 300

/** how dark a bottom sheet's scrim is, as Material's sheets draw it, which lifts as the sheet grows into a page. */
internal const val SHEET_SCRIM_ALPHA = 0.32f

/** the corner of a bottom sheet's top edge, which a growing sheet squares off. */
internal val SHEET_CORNER = 28.dp

// the share of the growth over which the sheet's own content fades out, and from which the page's fades in.
private const val OUTGOING_END = 0.3f
private const val INCOMING_START = 0.3f

/** a picture of part of a sheet, where it sat on the screen. */
internal class SheetPiece(
    /** its top-left corner on the screen, in pixels */
    val topLeft: Offset,
    /** what it showed */
    val image: ImageBitmap,
)

/**
 * a bottom sheet about to grow into a page: where its surface sat on the screen ([bounds], in pixels) and pictures of
 * what it showed ([pieces]), which fade out as the page fades in.
 */
internal class SheetGrowth(
    /** the sheet's surface on the screen, in pixels */
    val bounds: Rect,
    /** pictures of the sheet's parts, drawn over the growing surface while they fade */
    val pieces: List<SheetPiece>,
)

/** how opaque the sheet's own content is at [progress] (0 to 1) through its growth: gone by the first third. */
internal fun outgoingAlpha(progress: Float): Float = (1f - progress / OUTGOING_END).coerceIn(0f, 1f)

/** how opaque the page's content is at [progress] (0 to 1) through the growth: in from the first third on. */
internal fun incomingAlpha(progress: Float): Float = ((progress - INCOMING_START) / (1f - INCOMING_START)).coerceIn(0f, 1f)

/**
 * the growing surface at [progress] (0 to 1), in the page's own coordinates when the page sits at [pageOrigin] on the
 * screen with [pageSize]: from the sheet's bounds, rounded by [corner] pixels on top, to the whole page, square.
 */
internal fun growthBounds(growth: SheetGrowth, progress: Float, pageOrigin: Offset, pageSize: Size, corner: Float): RoundRect {
    val start = growth.bounds.translate(-pageOrigin)
    val radius = CornerRadius(lerp(corner, 0f, progress))
    return RoundRect(
        left = lerp(start.left.coerceAtLeast(0f), 0f, progress),
        top = lerp(start.top.coerceAtLeast(0f), 0f, progress),
        right = lerp(start.right.coerceAtMost(pageSize.width), pageSize.width, progress),
        bottom = pageSize.height,
        topLeftCornerRadius = radius,
        topRightCornerRadius = radius,
    )
}

// the growing surface as a clip.
private class GrowthShape(private val bounds: RoundRect) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline = Outline.Rounded(bounds)
}

/** what a part of the screen does while a sheet grows into a page. */
internal enum class GrowthPart {
    /** the page, which grows out of the sheet ([growFromSheet]) */
    PAGE,

    /** what the sheet covered, whose scrim lifts as the page covers it */
    UNDER,

    /** the strip under the status bar above all of it, whose scrim lifts too */
    STATUS_BAR,
}

/** how far a sheet growing into a page has come, and the colors and status bar it plays across. */
internal class GrowthMotion(
    /** how far it has come, 0 to 1 */
    val progress: State<Float>,
    /** the sheet's surface */
    val sheetColor: Color,
    /** the page's background */
    val pageColor: Color,
    /** the scrim the sheet drew over what it covered */
    val scrim: Color,
    /** how tall the status bar is */
    val statusBarHeight: Dp,
)

/** the growth's motion as [transition] moves to or from [grown], the state the sheet grows into, in step with it. */
@Composable
internal fun <S> rememberGrowthMotion(transition: Transition<S>, grown: S): GrowthMotion {
    val progress = transition.animateFloat(transitionSpec = { tween(GROW_MS, easing = OpenEasing) }, label = "grow") {
        if (it == grown) 1f else 0f
    }
    val scrim = MaterialTheme.colorScheme.scrim.copy(alpha = SHEET_SCRIM_ALPHA)
    val statusBarHeight = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    return GrowthMotion(progress, paper.card, paper.page, scrim, statusBarHeight)
}

/**
 * plays [part] of a sheet growing into a page while [growth] is set: the page grows ([growFromSheet]), and the scrim
 * over what it covers, and over the status bar, lifts as the [motion] goes from 0 to 1.
 */
internal fun Modifier.sheetGrowth(growth: SheetGrowth?, part: GrowthPart?, motion: GrowthMotion): Modifier = when {
    growth == null || part == null -> this
    part == GrowthPart.PAGE -> growFromSheet(growth, { motion.progress.value }, motion.sheetColor, motion.pageColor)
    part == GrowthPart.UNDER -> drawWithContent {
        drawContent()
        drawRect(motion.scrim, alpha = 1f - motion.progress.value)
    }
    else -> drawWithContent {
        drawContent()
        drawRect(motion.scrim, size = Size(size.width, motion.statusBarHeight.toPx()), alpha = 1f - motion.progress.value)
    }
}

/**
 * shows a page growing out of a bottom sheet while [growth] is set, as a container transform: the page is clipped to a
 * surface that rises from the sheet's bounds to fill it, its color going from [sheetColor] to [pageColor], the
 * sheet's pictures fading out over it as the page's content fades in. [progress] reads how far it has come (0 to 1).
 */
internal fun Modifier.growFromSheet(growth: SheetGrowth?, progress: () -> Float, sheetColor: Color, pageColor: Color): Modifier {
    if (growth == null) return this
    // where the page sits on the screen, from its last layout (which comes before its first draw).
    var pageOrigin = Offset.Zero
    return this
        .onGloballyPositioned { pageOrigin = it.positionOnScreen() }
        .graphicsLayer {
            shape = GrowthShape(growthBounds(growth, progress(), pageOrigin, size, SHEET_CORNER.toPx()))
            clip = true
        }
        .drawBehind { drawRect(lerp(sheetColor, pageColor, progress())) }
        .drawWithContent {
            drawContent()
            val shown = progress()
            val alpha = outgoingAlpha(shown)
            if (alpha > 0f) {
                val surface = growthBounds(growth, shown, pageOrigin, size, SHEET_CORNER.toPx())
                val shift = Offset(surface.left, surface.top) - (growth.bounds.topLeft - pageOrigin)
                for (piece in growth.pieces) {
                    val at = piece.topLeft - pageOrigin + shift
                    drawImage(piece.image, topLeft = at, alpha = alpha)
                }
            }
        }
        .graphicsLayer { alpha = incomingAlpha(progress()) }
}
