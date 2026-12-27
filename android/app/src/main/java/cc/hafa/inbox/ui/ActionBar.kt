package cc.hafa.inbox.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.ui.theme.paper
import cc.hafa.inbox.ui.theme.rowHighlight

/** one action of the bottom action bar or its More sheet. */
@Immutable
internal data class BarAction(
    /** what it is, for whoever runs it */
    val id: String,
    /** its name, under its icon or beside it */
    val label: String,
    /** its icon */
    val icon: ImageVector,
    /** its color */
    val tone: ToolTone = ToolTone.PLAIN,
)

/** how far the page's color fades in behind a bottom bar, above it. */
private val BAR_FADE = 24.dp

// where the fade behind a bottom bar turns solid, as a share of its height.
private const val BAR_FADE_SOLID = 0.4f

/**
 * the place of the bottom bars, the view bar and the action bar: the full width at the bottom,
 * above the navigation bar and [VIEW_BAR_GAP] up from it, the page's color fading in behind it so
 * rows scrolling under it don't crowd it.
 */
@Composable
internal fun BottomBarFrame(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit) {
    val pageColor = paper.page
    Box(
        modifier = modifier
            .fillMaxWidth()
            .background(Brush.verticalGradient(0f to pageColor.copy(alpha = 0f), BAR_FADE_SOLID to pageColor))
            .navigationBarsPadding()
            .padding(top = BAR_FADE, bottom = VIEW_BAR_GAP),
        content = content,
    )
}

@Composable
private fun barColor(tone: ToolTone): Color? = when (tone) {
    ToolTone.PLAIN -> null
    ToolTone.DONE -> paper.done
    ToolTone.ON -> paper.accent
    ToolTone.DANGER -> paper.danger
}

/**
 * the floating action bar at the bottom, the view bar's pill taking the full width: [actions] as
 * slots, each an icon over its name, then More ([onMore]) when given. A tap runs [onPick].
 */
@Composable
internal fun ActionBar(actions: List<BarAction>, onPick: (BarAction) -> Unit, onMore: (() -> Unit)?, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = VIEW_BAR_GAP)
            .height(VIEW_BAR_HEIGHT)
            .shadow(BAR_SHADOW, CircleShape)
            .background(paper.card, CircleShape)
            .border(1.dp, paper.separator, CircleShape)
            .padding(4.dp),
    ) {
        for (action in actions) {
            BarTab(
                name = action.label,
                icon = action.icon,
                selected = false,
                color = barColor(action.tone),
                modifier = Modifier
                    .clickable(role = Role.Button) { onPick(action) }
                    .clearAndSetSemantics {
                        contentDescription = action.label
                        role = Role.Button
                        onClick {
                            onPick(action)
                            true
                        }
                    },
            )
        }
        if (onMore != null) {
            BarTab(
                name = "More",
                icon = Icons.Outlined.MoreHoriz,
                selected = false,
                modifier = Modifier
                    .clickable(role = Role.Button, onClick = onMore)
                    .clearAndSetSemantics {
                        contentDescription = "More actions"
                        role = Role.Button
                        onClick {
                            onMore()
                            true
                        }
                    },
            )
        }
    }
}

/**
 * the action bar's More sheet, like the view bar's: [title] (what it acts on), then [actions] as
 * rows, top to bottom, Delete in the danger color. A pick slides the sheet away and runs [onPick].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ActionSheet(title: String, actions: List<BarAction>, onPick: (BarAction) -> Unit, onDismiss: () -> Unit) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val close = rememberSheetCloser(sheetState, onDismiss)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = paper.card,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Column(modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
            Text(
                title,
                color = paper.textSecondary,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 24.dp, end = 24.dp, bottom = 8.dp).semantics { heading() },
            )
            for (action in actions) {
                val color = if (action.tone == ToolTone.DANGER) paper.danger else paper.text
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp)
                        .heightIn(min = 52.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .rowHighlight(RoundedCornerShape(16.dp))
                        .clickable(role = Role.Button) {
                            if (!close.closing) {
                                close()
                                onPick(action)
                            }
                        }
                        .padding(horizontal = 12.dp),
                ) {
                    Icon(
                        action.icon,
                        contentDescription = null,
                        tint = if (action.tone == ToolTone.DANGER) paper.danger else paper.textSecondary,
                        modifier = Modifier.size(22.dp),
                    )
                    Text(action.label, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}
