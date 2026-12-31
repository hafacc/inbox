package cc.hafa.inbox.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.mail.MailModel
import cc.hafa.inbox.core.mail.Mailbox
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.View
import cc.hafa.inbox.core.runSuspendCatching
import cc.hafa.inbox.ui.theme.paper
import cc.hafa.inbox.ui.theme.rowHighlight
import kotlinx.coroutines.launch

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
 * view shown, by key ([shownView]), is marked. Picking a view or Sign out slides the sheet away
 * and runs [onView], [onOutbox] or [onSignOut]; the Focus switch flips in place. Settings instead
 * hands [onSettings] where the sheet sits and pictures of it, for the sheet to grow into the
 * Settings page ([growFromSheet]); that takes the sheet away at once, without sliding.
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
    onSettings: (SheetGrowth) -> Unit,
    onSignOut: () -> Unit,
    onDismiss: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val close = rememberSheetCloser(sheetState, onDismiss)
    val handle = remember { SheetPart() }
    val content = remember { SheetPart() }
    // rows do nothing once Settings is picked and the sheet is about to grow into it.
    val pick: (() -> Unit) -> Unit = { action ->
        if (!close.closing && !content.growing) {
            close()
            action()
        }
    }
    val scope = rememberCoroutineScope()
    // back, a scrim tap or a drag while the pictures for the growth are taken calls off Settings.
    var dismissed by remember { mutableStateOf(false) }
    val dismiss = {
        dismissed = true
        onDismiss()
    }
    handle.layer = rememberGraphicsLayer()
    content.layer = rememberGraphicsLayer()
    val growIntoSettings: () -> Unit = {
        if (!close.closing && !content.growing) {
            content.growing = true
            scope.launch {
                // the handle is the first thing on the surface, so its top is the surface's.
                val bounds = Rect(content.topLeft.x, handle.topLeft.y, content.topLeft.x + content.width, content.topLeft.y + content.height)
                // without a picture the surface still grows, only with nothing on it to fade.
                val pieces = listOf(handle, content).mapNotNull { part ->
                    part.layer?.let { layer -> runSuspendCatching { SheetPiece(part.topLeft, layer.toImageBitmap()) }.getOrNull() }
                }
                if (!dismissed) onSettings(SheetGrowth(bounds, pieces))
            }
        }
    }
    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = sheetState,
        containerColor = paper.card,
        dragHandle = { Box(modifier = Modifier.recordInto(handle)) { BottomSheetDefaults.DragHandle() } },
    ) {
        Column(modifier = Modifier.fillMaxWidth().recordInto(content).verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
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
                        failed = outbox.failed,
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
                onChange = { if (!content.growing) onFocus(it) },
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
                onClick = growIntoSettings,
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

/** where a part of the sheet sits on the screen, in pixels, and the layer its drawing is kept in. */
private class SheetPart {
    var topLeft = Offset.Zero
    var width = 0f
    var height = 0f
    var layer: GraphicsLayer? = null
    // whether Settings was picked, so a second tap does nothing.
    var growing = false
}

// keeps where the part sits and what it draws, so the sheet can grow from that picture.
private fun Modifier.recordInto(part: SheetPart): Modifier = this
    .onGloballyPositioned { coordinates ->
        part.topLeft = coordinates.positionOnScreen()
        part.width = coordinates.size.width.toFloat()
        part.height = coordinates.size.height.toFloat()
    }
    .drawWithContent {
        val layer = part.layer
        if (layer == null) {
            drawContent()
        } else {
            layer.record { this@drawWithContent.drawContent() }
            drawLayer(layer)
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

/** A view in the sheet's grid: its icon over its name, its [count] beside the name, or [failed] sends as a red badge on the icon. */
@Composable
private fun androidx.compose.foundation.layout.RowScope.GridView(
    name: String,
    icon: ImageVector,
    selected: Boolean,
    count: Long,
    onClick: () -> Unit,
    failed: Int = 0,
) {
    val tint = if (selected) paper.accentStrong else paper.textSecondary
    val said = when {
        failed > 0 -> "$name, $failed couldn't send"
        count <= 0 -> name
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
        Box {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
            if (failed > 0) {
                Text(
                    failed.toString(),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = paper.onDanger,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = 10.dp, y = (-6).dp)
                        .border(2.dp, if (selected) paper.accentSoft else paper.card, CircleShape)
                        .padding(2.dp)
                        .background(paper.danger, CircleShape)
                        .defaultMinSize(minWidth = 16.dp)
                        .padding(horizontal = 4.dp),
                )
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                name,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                color = tint,
                maxLines = 1,
            )
            if (count > 0 && failed == 0) {
                Text(
                    count.toString(),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = paper.faint,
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
