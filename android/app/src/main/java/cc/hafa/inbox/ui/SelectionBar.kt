package cc.hafa.inbox.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Label
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.AlarmOff
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Deselect
import androidx.compose.material.icons.outlined.MarkEmailRead
import androidx.compose.material.icons.outlined.MarkEmailUnread
import androidx.compose.material.icons.outlined.MoveToInbox
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.Report
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.SelectAll
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cc.hafa.inbox.core.mail.SelectionBarAction
import cc.hafa.inbox.core.mail.SelectionOffer
import cc.hafa.inbox.core.mail.selectionBar
import cc.hafa.inbox.ui.theme.paper

// the top bar's icons, the circle behind each, and the touch target around it, as on the web.
private val BAR_ICON = 20.dp
private val BAR_CIRCLE = 40.dp
private val BAR_TARGET = 48.dp

/** the selection's top bar height. */
internal val SELECTION_TOP_BAR_HEIGHT = 56.dp

/** a round icon-only button of the selection's top bar: a [BAR_CIRCLE] circle in a [BAR_TARGET] tap. */
@Composable
private fun BarIcon(icon: ImageVector, label: String, onClick: () -> Unit, size: Dp = BAR_ICON) {
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(width = BAR_TARGET, height = BAR_TARGET)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClickLabel = label, onClick = onClick)
            .semantics { contentDescription = label },
    ) {
        Icon(icon, contentDescription = null, tint = paper.text, modifier = Modifier.size(size))
    }
}

/**
 * the bar at the top of the screen while threads and todos are selected, in the large title's
 * place, as the web's at phone width: Clear, how many ("3 selected"), and Select all (or none).
 * Their actions are on the bottom action bar ([selectionBarActions]).
 */
@Composable
fun SelectionTopBar(
    count: Int,
    allSelected: Boolean,
    onClear: () -> Unit,
    onSelectAll: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier.fillMaxWidth().height(SELECTION_TOP_BAR_HEIGHT).padding(horizontal = 4.dp),
    ) {
        BarIcon(Icons.Outlined.Close, "Clear selection", onClear)
        Text(
            "$count selected",
            style = MaterialTheme.typography.titleMedium.copy(fontSize = 19.sp, fontFeatureSettings = "tnum"),
            fontWeight = FontWeight.SemiBold,
            color = paper.text,
            maxLines = 1,
            modifier = Modifier
                .weight(1f)
                .padding(start = 8.dp)
                .semantics { liveRegion = LiveRegionMode.Polite },
        )
        BarIcon(if (allSelected) Icons.Outlined.Deselect else Icons.Outlined.SelectAll, if (allSelected) "Select none" else "Select all", onSelectAll)
    }
}

/** the selection's actions: the action bar's slots, then its More sheet. */
internal data class SelectionActions(
    /** the bar's slots, left to right */
    val bar: List<BarAction>,
    /** the More sheet's rows, top to bottom */
    val more: List<BarAction>,
)

/**
 * the selection's actions on the bottom action bar ([selectionBar]), as [offer] has them: Done (or
 * Move to inbox), Snooze (or Wake now), Pin (Unpin unless it pins) and Label as slots; a Done or
 * Snooze so displaced, Mark read, Spam and Delete (Move to inbox for threads all in the trash) in its
 * More sheet. Each action's id is its [SelectionBarAction] name.
 */
internal fun selectionBarActions(offer: SelectionOffer): SelectionActions {
    val pinOn = offer.pinOn
    fun look(action: SelectionBarAction): BarAction = when (action) {
        SelectionBarAction.DONE -> BarAction(action.name, "Done", Icons.Outlined.Check, ToolTone.DONE)
        SelectionBarAction.INBOX -> BarAction(action.name, "Move to inbox", Icons.Outlined.MoveToInbox)
        SelectionBarAction.SNOOZE -> BarAction(action.name, "Snooze", Icons.Outlined.Schedule)
        SelectionBarAction.WAKE -> BarAction(action.name, "Wake now", Icons.Outlined.AlarmOff)
        SelectionBarAction.PIN -> if (pinOn) {
            BarAction(action.name, "Pin", Icons.Outlined.PushPin)
        } else {
            BarAction(action.name, "Unpin", Icons.Filled.PushPin)
        }
        SelectionBarAction.LABEL -> BarAction(action.name, "Label", Icons.AutoMirrored.Outlined.Label)
        SelectionBarAction.READ -> if (offer.unreadOn) {
            BarAction(action.name, "Mark unread", Icons.Outlined.MarkEmailUnread)
        } else {
            BarAction(action.name, "Mark read", Icons.Outlined.MarkEmailRead)
        }
        SelectionBarAction.SPAM -> if (offer.spamOn) {
            BarAction(action.name, "Report spam", Icons.Outlined.Report)
        } else {
            BarAction(action.name, "Not spam", Icons.Outlined.VerifiedUser)
        }
        SelectionBarAction.DELETE -> if (offer.untrash) {
            BarAction(action.name, "Move to inbox", Icons.Outlined.MoveToInbox)
        } else {
            BarAction(action.name, "Delete", Icons.Outlined.Delete, ToolTone.DANGER)
        }
    }
    val placed = selectionBar(offer.available)
    return SelectionActions(placed.bar.map(::look), placed.more.map(::look))
}
