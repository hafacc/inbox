package cc.hafa.inbox.ui

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.hold.HOLD_MS
import cc.hafa.inbox.ui.theme.GeistMono
import cc.hafa.inbox.ui.theme.paper
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.roundToInt

/**
 * each press in turn: a tap runs [onTap] (when given; otherwise it is left to a click around it), a
 * drag or a lost finger is left to the list and the row's swipe, and a hold of [HOLD_MS] runs
 * [onHold] with where the press went down, in root pixels (null when this input is no longer
 * placed). A hold [onHold] takes (returns true) ticks and keeps the rest of the press, up to its
 * lift, from everything else, so it neither scrolls, swipes nor taps. [claim] takes every press
 * from the list at once, so it never scrolls. [throughChildren] also holds on a press a button
 * inside took (a row's avatar). [takes] says whether a press going down there (local pixels) is
 * this input's at all. [pass] is the pass the press is first seen in, before the hold. [placed] is
 * where this input sits.
 */
internal suspend fun PointerInputScope.holdGestures(
    haptics: HapticFeedback,
    claim: Boolean,
    onTap: (() -> Unit)?,
    onHold: (pressedAt: Offset?) -> Boolean,
    throughChildren: Boolean = false,
    takes: (Offset) -> Boolean = { true },
    pass: PointerEventPass = PointerEventPass.Main,
    placed: () -> LayoutCoordinates?,
) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = !throughChildren, pass = pass)
        if (!takes(down.position)) return@awaitEachGesture
        if (claim) down.consume()
        // true for a tap, false for a drag or a lost finger, null once the hold lasted.
        val before = withTimeoutOrNull(HOLD_MS) {
            var outcome: Boolean? = null
            while (outcome == null) {
                val change = awaitPointerEvent(pass).changes.firstOrNull { it.id == down.id }
                // a gesture the system cancels ends in an up that comes already consumed.
                outcome = when {
                    change == null || change.isConsumed -> false
                    !change.pressed -> {
                        if (onTap != null) change.consume()
                        true
                    }
                    (change.position - down.position).getDistance() > viewConfiguration.touchSlop -> false
                    else -> null
                }
            }
            outcome
        }
        when (before) {
            true -> onTap?.invoke()
            false -> Unit
            null -> {
                val pressedAt = placed()?.takeIf { it.isAttached }?.localToRoot(down.position)
                if (onHold(pressedAt)) {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    while (true) {
                        // taken before anything inside sees it, so the lift doesn't also tap what is under the finger.
                        val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                        change.consume()
                        if (!change.pressed) break
                    }
                }
            }
        }
    }
}

/** one entry of a link's popup menu. */
@Immutable
internal data class LinkMenuItem(
    /** what the entry is, for whoever acts on it */
    val id: String,
    /** its name */
    val label: String,
    /** its icon */
    val icon: ImageVector,
)

/** a link's popup menu to show. */
@Immutable
internal data class LinkMenuSpec(
    /** where it opens: the finger, in the window's (root) pixels */
    val at: Offset,
    /** the link's full address, shown on top and not clickable; null for none */
    val address: String?,
    /** its entries, top to bottom */
    val items: List<LinkMenuItem>,
    /** run a picked entry */
    val onPick: (LinkMenuItem) -> Unit,
    /** the menu closed, picked or not */
    val onClose: () -> Unit = {},
)

/** the link menu showing, if any. */
@Stable
internal class LinkMenuState {
    /** the menu shown, or null */
    var spec by mutableStateOf<LinkMenuSpec?>(null)
        private set

    /** open [shown] at its place, closing any other. */
    fun show(shown: LinkMenuSpec) {
        close()
        spec = shown
    }

    /** pick [item]: close and run it. */
    fun pick(item: LinkMenuItem) {
        val shown = spec ?: return
        close()
        shown.onPick(item)
    }

    /** close without picking. */
    fun close() {
        val shown = spec ?: return
        spec = null
        shown.onClose()
    }
}

/** the window's link menu, or null outside a [LinkMenuHost]. */
internal val LocalLinkMenu = staticCompositionLocalOf<LinkMenuState?> { null }

/**
 * the window's link menu over [content]: Android's popup menu, opened at the finger by a hold on a
 * link ([LinkMenuState.show]), the link's address on top. A tap away or Back closes it. [state] is
 * the menu's, given to see what it shows.
 */
@Composable
internal fun LinkMenuHost(state: LinkMenuState = remember { LinkMenuState() }, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalLinkMenu provides state) {
        Box(Modifier.fillMaxSize()) {
            content()
            state.spec?.let { spec ->
                Box(Modifier.offset { IntOffset(spec.at.x.roundToInt(), spec.at.y.roundToInt()) }) {
                    DropdownMenu(expanded = true, onDismissRequest = state::close, containerColor = paper.raised) {
                        spec.address?.let { address ->
                            Text(
                                address,
                                style = MaterialTheme.typography.bodySmall.copy(fontFamily = GeistMono),
                                color = paper.textSecondary,
                                modifier = Modifier
                                    .widthIn(max = 280.dp)
                                    .padding(horizontal = 16.dp, vertical = 10.dp)
                                    .semantics { heading() },
                            )
                            HorizontalDivider(color = paper.separator)
                        }
                        for (item in spec.items) {
                            DropdownMenuItem(
                                text = { Text(item.label, color = paper.text) },
                                leadingIcon = { Icon(item.icon, contentDescription = null, tint = paper.textSecondary) },
                                onClick = { state.pick(item) },
                            )
                        }
                    }
                }
            }
        }
    }
}
