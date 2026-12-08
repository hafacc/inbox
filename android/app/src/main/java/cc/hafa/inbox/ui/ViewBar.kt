package cc.hafa.inbox.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Inbox
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Report
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.mail.Mailbox
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.ui.theme.paper
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.collectLatest

/** A mailbox's icon, on the view bar's tabs and in the More sheet. */
internal fun mailboxIcon(box: Mailbox): ImageVector = when (box) {
    Mailbox.INBOX -> Icons.Outlined.Inbox
    Mailbox.SNOOZED -> Icons.Outlined.Schedule
    Mailbox.DONE -> Icons.Outlined.Check
    Mailbox.SENT -> Icons.AutoMirrored.Outlined.Send
    Mailbox.DRAFTS -> Icons.Outlined.Description
    Mailbox.SPAM -> Icons.Outlined.Report
}

/** The Todos view's icon, on the view bar's tab. */
internal val TodosIcon: ImageVector get() = Icons.Outlined.TaskAlt

/** The view bar's height, and its round search button's size. */
internal val VIEW_BAR_HEIGHT = 60.dp

/** How far the view bar keeps from the bottom of the screen (above the navigation bar) and from its sides. */
internal val VIEW_BAR_GAP = 16.dp

// The soft shadow under the bar and its search button.
private val BAR_SHADOW = 8.dp

/** Asks for a list to scroll back to its top, as a tap on the current view's tab does. */
@Stable
class TopRequests {
    private val requests = MutableSharedFlow<Unit>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    /** Scroll the list following these requests to its top. */
    fun request() {
        requests.tryEmit(Unit)
    }

    /** Scroll [list] to its top on each request: gliding, or at once with the system's animations off. */
    @Composable
    fun Follow(list: LazyListState) {
        val animate = animationsOn()
        LaunchedEffect(list, animate) {
            requests.collectLatest { if (animate) list.animateScrollToItem(0) else list.scrollToItem(0) }
        }
    }
}

/** The views the bar has a tab for, in its order: Todos only while todos are on. */
internal fun barViews(todosOn: Boolean): List<View> =
    listOfNotNull(View.INBOX, View.Fixed(Mailbox.SNOOZED), View.Todos.takeIf { todosOn }, View.Fixed(Mailbox.DONE))

// A tab's name and icon.
private fun tabLook(view: View): Pair<String, ImageVector> = when (view) {
    is View.Fixed -> view.box.title to mailboxIcon(view.box)
    View.Todos -> "Todos" to TodosIcon
    else -> "" to Icons.Outlined.Inbox
}

/**
 * The floating bar at the bottom of the lists: a tab for Inbox, Snoozed, Todos (when [todosOn]) and
 * Done, then More, and a round search button beside it. The tab of [current] is marked, or More's when
 * [current] has no tab of its own (null for a page such as the Outbox). A tap on another tab runs
 * [onPick] with its view, on the current one [onTop]; More runs [onMore] and carries the settings
 * problem dot when [settingsAlert]; the search button runs [onSearch].
 */
@Composable
internal fun ViewBar(
    current: View?,
    todosOn: Boolean,
    settingsAlert: Boolean,
    onPick: (View) -> Unit,
    onTop: () -> Unit,
    onMore: () -> Unit,
    onSearch: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val views = barViews(todosOn)
    Row(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier.fillMaxWidth().padding(horizontal = VIEW_BAR_GAP),
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .height(VIEW_BAR_HEIGHT)
                .shadow(BAR_SHADOW, CircleShape)
                .background(paper.card, CircleShape)
                .border(1.dp, paper.separator, CircleShape)
                .padding(4.dp)
                .selectableGroup(),
        ) {
            for (view in views) {
                val (name, icon) = tabLook(view)
                val selected = view == current
                BarTab(
                    name = name,
                    icon = icon,
                    selected = selected,
                    modifier = Modifier.selectable(selected = selected, role = Role.Tab) { if (selected) onTop() else onPick(view) },
                )
            }
            BarTab(
                name = "More",
                icon = Icons.Outlined.MoreHoriz,
                selected = current !in views,
                alert = settingsAlert,
                modifier = Modifier
                    .semantics { selected = current !in views }
                    .clickable(role = Role.Tab, onClickLabel = "Open more views and settings", onClick = onMore),
            )
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(VIEW_BAR_HEIGHT)
                .shadow(BAR_SHADOW, CircleShape)
                .background(paper.card, CircleShape)
                .border(1.dp, paper.separator, CircleShape)
                .clip(CircleShape)
                .clickable(role = Role.Button, onClick = onSearch)
                .semantics { contentDescription = "Search" },
        ) {
            Icon(Icons.Outlined.Search, contentDescription = null, tint = paper.text, modifier = Modifier.size(24.dp))
        }
    }
}

/** One tab: [icon] over [name], on the accent's soft pill while [selected]; [alert] adds the problem dot. */
@Composable
private fun RowScope.BarTab(name: String, icon: ImageVector, selected: Boolean, modifier: Modifier, alert: Boolean = false) {
    val tint = if (selected) paper.accentStrong else paper.textSecondary
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
        modifier = Modifier
            .weight(1f)
            .fillMaxHeight()
            .clip(TAB_SHAPE)
            .background(if (selected) paper.accentSoft else Color.Transparent)
            .then(modifier),
    ) {
        IndicatorDot(show = alert, tone = DotTone.PROBLEM, ring = if (selected) paper.accentSoft else paper.card, round = true) {
            Icon(
                icon,
                contentDescription = if (alert) "Your @hafa.cc address isn't set up" else null,
                tint = tint,
                modifier = Modifier.size(22.dp),
            )
        }
        Text(
            name,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = tint,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

private val TAB_SHAPE = RoundedCornerShape(26.dp)

/**
 * A list's large title: the view's [title] at the top of the list, scrolling away with it, and the
 * small [actions] beside it on the right.
 */
@Composable
internal fun LargeTitle(title: String, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 20.dp, bottom = 4.dp),
    ) {
        Text(
            title,
            style = MaterialTheme.typography.headlineLarge,
            fontWeight = FontWeight.Bold,
            color = paper.text,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(vertical = 4.dp).semantics { heading() },
        )
        actions()
    }
}
