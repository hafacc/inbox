package cc.hafa.inbox.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CenterFocusStrong
import androidx.compose.material.icons.outlined.Outbox
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.mail.MailModel
import cc.hafa.inbox.core.mail.Mailbox
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.ui.theme.paper
import cc.hafa.inbox.ui.theme.rowHighlight

/** The Outbox's place in the More sheet: how many sends wait, and how many of them failed. */
internal data class OutboxCount(
    /** sends waiting */
    val count: Int,
    /** of those, the ones that failed */
    val failed: Int,
)

/** The More sheet's view key for the Outbox page. */
internal const val OUTBOX_VIEW = "outbox"

/**
 * The views and settings the view bar has no tab for, opened by its More tab: Sent, Drafts, the
 * Outbox ([outbox], while it is listed) and Spam, then the labels shown in the menu, the Focus
 * switch, Settings (with the problem dot when [settingsAlert]) and the account with Sign out. The
 * view shown, by key ([shownView]), is marked. Picking a view, Settings or Sign out slides the
 * sheet away and runs [onView], [onOutbox], [onSettings] or [onSignOut]; the Focus switch flips
 * in place.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MoreSheet(
    model: MailModel,
    shownView: String,
    outbox: OutboxCount?,
    settingsAlert: Boolean,
    focusOn: Boolean,
    onFocus: (Boolean) -> Unit,
    onView: (View) -> Unit,
    onOutbox: () -> Unit,
    onSettings: () -> Unit,
    onSignOut: () -> Unit,
    onDismiss: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val close = rememberSheetCloser(sheetState, onDismiss)
    val pick: (() -> Unit) -> Unit = { action ->
        if (!close.closing) {
            close()
            action()
        }
    }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = paper.card,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Column(modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
            SheetHeading("More views")
            Row(modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp)) {
                for (box in listOf(Mailbox.SENT, Mailbox.DRAFTS)) {
                    val view = View.Fixed(box)
                    GridView(
                        name = box.title,
                        icon = mailboxIcon(box),
                        selected = shownView == view.key,
                        count = if (box == Mailbox.DRAFTS) model.draftCount else 0,
                        onClick = { pick { onView(view) } },
                    )
                }
                if (outbox != null) {
                    GridView(
                        name = "Outbox",
                        icon = Icons.Outlined.Outbox,
                        selected = shownView == OUTBOX_VIEW,
                        count = outbox.count.toLong(),
                        // Failed sends turn the count red, as on the web.
                        countAlert = if (outbox.failed > 0) "${outbox.failed} couldn't send" else null,
                        onClick = { pick(onOutbox) },
                    )
                }
                val spam = View.Fixed(Mailbox.SPAM)
                GridView(
                    name = Mailbox.SPAM.title,
                    icon = mailboxIcon(Mailbox.SPAM),
                    selected = shownView == spam.key,
                    count = 0,
                    onClick = { pick { onView(spam) } },
                )
            }
            val labels = model.drawerLabels
            if (labels.isNotEmpty()) {
                SheetHeading("Labels", Modifier.padding(top = 12.dp))
                for (label in labels) {
                    val view = View.Label(label.id)
                    val icon = model.labelPrefs[label.id]?.icon
                    SheetRow(
                        title = label.name,
                        selected = shownView == view.key,
                        count = model.labelCounts[label.id]?.toLong() ?: 0,
                        leading = {
                            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                LabelMark(label, icon, if (icon == null) 14.dp else 20.dp, plain = true)
                            }
                        },
                        onClick = { pick { onView(view) } },
                    )
                }
            }
            HorizontalDivider(color = paper.separator, modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp))
            SwitchRow(
                title = "Focus",
                checked = focusOn,
                onChange = onFocus,
                detail = "Only pinned mail and todos in the inbox",
                icon = Icons.Outlined.CenterFocusStrong,
                minHeight = 56.dp,
                padding = PaddingValues(horizontal = 24.dp),
            )
            SheetRow(
                title = "Settings",
                selected = false,
                count = 0,
                leading = {
                    IndicatorDot(show = settingsAlert, tone = DotTone.PROBLEM, ring = paper.card) {
                        Icon(
                            Icons.Outlined.Settings,
                            contentDescription = if (settingsAlert) "Your @hafa.cc address isn't set up" else null,
                            tint = paper.textSecondary,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                },
                onClick = { pick(onSettings) },
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 22.dp, end = 12.dp),
            ) {
                Avatar(Person("", model.email), size = 24.dp, single = true)
                Text(
                    model.email,
                    color = paper.text,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = { pick(onSignOut) }) {
                    Text("Sign out", color = paper.accentStrong, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

/** A group's small heading in the sheet. */
@Composable
private fun SheetHeading(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = MaterialTheme.typography.labelLarge,
        fontWeight = FontWeight.SemiBold,
        color = paper.textSecondary,
        modifier = modifier.padding(horizontal = 24.dp, vertical = 8.dp).semantics { heading() },
    )
}

/** A view in the sheet's grid: its icon over its name, its [count] beside the name (red with [countAlert]). */
@Composable
private fun androidx.compose.foundation.layout.RowScope.GridView(
    name: String,
    icon: ImageVector,
    selected: Boolean,
    count: Long,
    onClick: () -> Unit,
    countAlert: String? = null,
) {
    val tint = if (selected) paper.accentStrong else paper.textSecondary
    val said = when {
        count <= 0 -> name
        countAlert != null -> "$name, $count, $countAlert"
        else -> "$name, $count"
    }
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically),
        modifier = Modifier
            .weight(1f)
            .height(76.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(if (selected) paper.accentSoft else Color.Transparent)
            .rowHighlight(RoundedCornerShape(16.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .clearAndSetSemantics {
                contentDescription = said
                this.selected = selected
            },
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                name,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                color = tint,
                maxLines = 1,
            )
            if (count > 0) {
                Text(
                    count.toString(),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = if (countAlert != null) paper.danger else paper.faint,
                )
            }
        }
    }
}

/** A row of the sheet: [leading], [title] and its [count]; the view shown is on the accent's soft pill. */
@Composable
private fun SheetRow(title: String, selected: Boolean, count: Long, leading: @Composable () -> Unit, onClick: () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp)
            .heightIn(min = 52.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(if (selected) paper.accentSoft else Color.Transparent)
            .rowHighlight(RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = 12.dp),
    ) {
        leading()
        Text(
            title,
            color = if (selected) paper.accentStrong else paper.text,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (count > 0) Text(count.toString(), style = MaterialTheme.typography.bodySmall, color = paper.faint)
    }
}
