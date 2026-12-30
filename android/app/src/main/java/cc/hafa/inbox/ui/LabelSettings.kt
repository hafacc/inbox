package cc.hafa.inbox.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import cc.hafa.inbox.core.gmail.GmailLabel
import cc.hafa.inbox.core.label.LABEL_NAME_ORDER
import cc.hafa.inbox.core.label.LABEL_SWATCHES
import cc.hafa.inbox.core.label.LabelIcons
import cc.hafa.inbox.core.label.LabelPrefs
import cc.hafa.inbox.core.label.NO_ICON
import cc.hafa.inbox.core.label.labelNameError
import cc.hafa.inbox.core.label.leafName
import cc.hafa.inbox.core.label.nestedName
import cc.hafa.inbox.core.label.parentName
import cc.hafa.inbox.core.mail.MailModel
import cc.hafa.inbox.core.theme.labelTone
import cc.hafa.inbox.core.todo.LabelTags
import cc.hafa.inbox.core.todo.TodoState
import cc.hafa.inbox.core.todo.UnlabeledTag
import cc.hafa.inbox.mail.MailState
import cc.hafa.inbox.ui.theme.fieldFrame
import cc.hafa.inbox.ui.theme.paper
import cc.hafa.inbox.ui.theme.rowHighlight

private val DEFAULT_PREFS = LabelPrefs(sidebar = true, bundle = true, icon = null)

/** A label's mark: its chosen icon, or a dot, in a soft circle of its color. */
@Composable
fun LabelMark(label: GmailLabel?, icon: String?, size: Dp, plain: Boolean = false) {
    val color = labelColor(label)
    val vector = icon?.let { LABEL_ICON_VECTORS[it] }
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(size)
            .then(if (plain) Modifier else Modifier.background(color.copy(alpha = 0.18f).compositeOver(paper.card), CircleShape)),
    ) {
        if (vector != null) {
            Icon(vector, contentDescription = null, tint = color, modifier = Modifier.size(if (plain) size else size * 0.5f))
        } else {
            Box(Modifier.size(if (plain) size * 0.7f else size * 0.28f).background(color, CircleShape))
        }
    }
}

// the field a refused label name came from in the label sheet.
private enum class ErrorFrom { Name, Parent }

/**
 * One label's settings in a sheet: its name, its parent ("Nest under"), color and icon (user labels only; Gmail's categories
 * keep theirs), shown in the menu, and bundled in the inbox. From a row of Settings › Labels ([inList]), which has the name
 * and switches, it holds only the rest, under the label's name.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun LabelSettingsSheet(state: MailState, label: GmailLabel, prefs: LabelPrefs?, inList: Boolean = false, onDismiss: () -> Unit) {
    val current = prefs ?: DEFAULT_PREFS
    val editable = !LabelIcons.isCategory(label.id)
    val naming = editable && !inList
    var draftName by remember(label.name) { mutableStateOf(leafName(label.name)) }
    var error by remember(label.name) { mutableStateOf<String?>(null) }
    var parentMenu by remember { mutableStateOf(false) }
    val model by state.model.collectAsStateWithLifecycle()
    // which field the refused name came from, so its bubble points at that field.
    var errorFrom by remember { mutableStateOf(ErrorFrom.Name) }
    fun rename(parent: String? = parentName(label.name), from: ErrorFrom = ErrorFrom.Name) {
        val full = nestedName(parent, draftName)
        if (full == label.name) return
        error = labelNameError(state.model.value.labels, full, label.id)
        errorFrom = from
        if (error == null) state.renameLabel(label.id, full)
    }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = paper.card,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(start = 24.dp, end = 24.dp, bottom = 24.dp),
        ) {
            // the name heads the sheet where it can't be typed into here; where it can, its field does, beside the mark.
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                LabelMark(label, current.icon, 36.dp)
                if (naming) {
                    Box(
                        contentAlignment = Alignment.CenterStart,
                        modifier = Modifier
                            .weight(1f)
                            .heightIn(min = 48.dp)
                            .fieldFrame(problem = error != null, shape = RoundedCornerShape(14.dp))
                            .padding(horizontal = 14.dp),
                    ) {
                        BasicTextField(
                            value = draftName,
                            onValueChange = {
                                draftName = it
                                error = null
                            },
                            singleLine = true,
                            textStyle = MaterialTheme.typography.bodyLarge.copy(color = paper.text),
                            cursorBrush = SolidColor(paper.accent),
                            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                            keyboardActions = KeyboardActions(onDone = { rename() }),
                            modifier = Modifier
                                .fillMaxWidth()
                                .onFocusChanged { if (!it.isFocused) rename() }
                                .semantics {
                                    contentDescription = "Label name"
                                    error?.let { this.error(it) }
                                },
                        )
                        FieldErrorBubble(error.takeIf { errorFrom == ErrorFrom.Name })
                    }
                } else {
                    Text(label.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = paper.text)
                }
            }
            if (editable) {
                Box(Modifier.padding(top = if (naming) 8.dp else 16.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 48.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .border(1.dp, paper.border, RoundedCornerShape(14.dp))
                            .clickable(onClickLabel = "Move") { parentMenu = true }
                            .padding(horizontal = 14.dp),
                    ) {
                        Text("Nest under", color = paper.textSecondary, modifier = Modifier.weight(1f))
                        Text(parentName(label.name) ?: "Top level", color = paper.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    FieldErrorBubble(error.takeIf { errorFrom == ErrorFrom.Parent })
                    DropdownMenu(expanded = parentMenu, onDismissRequest = { parentMenu = false }, containerColor = paper.raised) {
                        DropdownMenuItem(text = { Text("Top level", color = paper.text) }, onClick = {
                            parentMenu = false
                            rename(null, ErrorFrom.Parent)
                        })
                        // any user label but itself and those nested under it.
                        val inside = "${label.name.lowercase()}/"
                        for (option in model.userLabels) {
                            if (option.id == label.id || option.name.lowercase().startsWith(inside)) continue
                            DropdownMenuItem(text = { Text(option.name, color = paper.text) }, onClick = {
                                parentMenu = false
                                rename(option.name, ErrorFrom.Parent)
                            })
                        }
                    }
                }
                val chosenTone = labelTone(label.color?.backgroundColor)
                FlowRow(modifier = Modifier.padding(top = 8.dp)) {
                    for ((tone, swatch) in LABEL_SWATCHES) {
                        val chosen = chosenTone == tone
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .size(44.dp)
                                .clip(CircleShape)
                                .selectable(selected = chosen, role = Role.RadioButton) { state.colorLabel(label.id, swatch) }
                                .semantics { contentDescription = tone.replaceFirstChar(Char::uppercase) },
                        ) {
                            Box(
                                contentAlignment = Alignment.Center,
                                modifier = Modifier.size(30.dp).background(paper.labelTones.getValue(tone), CircleShape),
                            ) {
                                if (chosen) Icon(Icons.Outlined.Check, contentDescription = null, tint = paper.card, modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }
            if (!inList) {
                Column(modifier = Modifier.padding(top = 12.dp)) {
                    SwitchRow("Show in More", current.sidebar, { state.setLabelPrefs(label.id, mapOf("sidebar" to it)) })
                    SwitchRow(
                        "Bundle in inbox",
                        current.bundle,
                        { state.setLabelPrefs(label.id, mapOf("bundle" to it)) },
                        detail = "Three or more threads fold into one row.",
                    )
                }
            }
            if (editable) IconPicker(current.icon) { state.setLabelPrefs(label.id, mapOf("icon" to it)) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun IconPicker(chosen: String?, onPick: (String) -> Unit) {
    SectionHeading("Icon", Modifier.padding(top = 16.dp, bottom = 8.dp))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        IconChoice("No icon", chosen == null, { onPick(NO_ICON) }) {
            Icon(Icons.Outlined.Block, contentDescription = null, modifier = Modifier.size(20.dp))
        }
        for (choice in LabelIcons.icons) {
            val vector = LABEL_ICON_VECTORS[choice.id] ?: continue
            IconChoice(choice.name, chosen == choice.id, { onPick(choice.id) }) {
                Icon(vector, contentDescription = null, modifier = Modifier.size(20.dp))
            }
        }
    }
}

@Composable
private fun IconChoice(name: String, selected: Boolean, onPick: () -> Unit, icon: @Composable () -> Unit) {
    val tint = if (selected) paper.onAccent else paper.textSecondary
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .background(if (selected) paper.accent else paper.card)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onPick)
            .semantics { contentDescription = name },
    ) {
        CompositionLocalProvider(LocalContentColor provides tint) { icon() }
    }
}

// A row of Settings › Labels: a label, or a todo tag that names none yet, placed by the name of
// the label it would make.
private sealed interface LabelListRow {
    val name: String

    // how deep it is nested: the `/`s in its name.
    val depth: Int get() = name.count { it == '/' }

    class Label(val label: GmailLabel) : LabelListRow {
        override val name: String get() = label.name
    }

    class Tag(val tag: UnlabeledTag) : LabelListRow {
        override val name: String get() = tag.label

        // tags don't nest.
        override val depth: Int get() = 0
    }
}

// Indent of one level of nesting.
private val NEST_INDENT = 24.dp

/**
 * Settings › Labels: one list of the labels, nested as their names are, each renamed by a tap on its
 * name, with its menu and bundle switches and a button for its settings sheet; the tags of the todos
 * a label could bundle that name no label yet sit in it where their label would, a tap on the row
 * making the tag a label; New label in the top bar makes one.
 */
@Composable
fun LabelsSettingsScreen(state: MailState, model: MailModel, onBack: () -> Unit, onOpen: (String) -> Unit) {
    ScreenBackHandler(onBack = onBack)
    var creating by remember { mutableStateOf(false) }
    // the label being renamed in its row, by id.
    var renaming by remember { mutableStateOf<String?>(null) }
    // nothing while todos are hidden or before the labels have loaded, when every tag would look unlabeled.
    val tags = remember(model.todosOn, model.todos, model.labels, model.labelsLoaded) {
        if (model.todosOn && model.labelsLoaded) {
            LabelTags.unlabeledTags(model.todos.filter { it.state != TodoState.DONE }.map { it.text }, model.labels)
        } else {
            emptyList()
        }
    }
    val rows = remember(model.listLabels, tags) {
        (model.listLabels.map { LabelListRow.Label(it) } + tags.map { LabelListRow.Tag(it) }).sortedWith(compareBy(LABEL_NAME_ORDER) { it.name })
    }
    Column(modifier = Modifier.fillMaxSize().background(paper.page)) {
        PlainTopBar("Labels", onBack) {
            TextButton(onClick = { creating = true }) { Text("New label", color = paper.accent, fontWeight = FontWeight.SemiBold) }
        }
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(start = 12.dp, end = 12.dp, top = 8.dp, bottom = 4.dp),
        ) {
            if (rows.isEmpty()) {
                Text("No labels yet.", color = paper.faint, modifier = Modifier.padding(16.dp))
            } else {
                SettingsCard {
                    rows.forEachIndexed { index, row ->
                        val indent = NEST_INDENT * row.depth
                        if (index > 0) HorizontalDivider(color = paper.separator, modifier = Modifier.padding(start = 16.dp + indent))
                        when (row) {
                            is LabelListRow.Label -> LabelListLabelRow(
                                state = state,
                                label = row.label,
                                prefs = model.labelPrefs[row.label.id] ?: DEFAULT_PREFS,
                                indent = indent,
                                renaming = renaming == row.label.id,
                                // a field leaving as another row's name is tapped mustn't end that rename.
                                onRename = { on -> renaming = if (on) row.label.id else renaming.takeIf { it != row.label.id } },
                                onOpen = onOpen,
                            )
                            is LabelListRow.Tag -> LabelListTagRow(row.tag, indent) { state.createLabel(row.tag.label, null) }
                        }
                    }
                }
            }
        }
    }
    if (creating) NewLabelSheet(state, model.userLabels, onDismiss = { creating = false })
}

// A label's row: its mark and name (its last part, when nested), which a tap turns into a field to
// rename it, its menu and bundle switches, and its settings button; Gmail's categories keep their
// names and have nothing more to set.
@Composable
private fun LabelListLabelRow(
    state: MailState,
    label: GmailLabel,
    prefs: LabelPrefs,
    indent: Dp,
    renaming: Boolean,
    onRename: (Boolean) -> Unit,
    onOpen: (String) -> Unit,
) {
    val editable = !LabelIcons.isCategory(label.id)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 64.dp)
            .padding(start = 16.dp + indent, end = 4.dp),
    ) {
        LabelMark(label, prefs.icon, 36.dp)
        Box(Modifier.weight(1f)) {
            if (renaming) {
                RenameField(state, label, onDone = { onRename(false) })
            } else {
                Text(
                    leafName(label.name),
                    color = paper.text,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .then(if (editable) Modifier.clickable(onClickLabel = "Rename") { onRename(true) } else Modifier)
                        .padding(horizontal = 4.dp, vertical = 10.dp)
                        .semantics { contentDescription = label.name },
                )
            }
        }
        CompactSwitch("More", "Show ${label.name} in More", prefs.sidebar) {
            state.setLabelPrefs(label.id, mapOf("sidebar" to it))
        }
        CompactSwitch("Bundle", "Bundle ${label.name} in the inbox", prefs.bundle) {
            state.setLabelPrefs(label.id, mapOf("bundle" to it))
        }
        if (editable) {
            IconButton(onClick = { onOpen(label.id) }) {
                Icon(Icons.Outlined.Tune, contentDescription = "${label.name} settings", tint = paper.textSecondary)
            }
        } else {
            Spacer(Modifier.size(48.dp))
        }
    }
}

// A label's name as a field in its row: Done or leaving it keeps the name unless it can't be used,
// when it stays open saying why; Back or Escape puts the old name back.
@Composable
private fun RenameField(state: MailState, label: GmailLabel, onDone: () -> Unit) {
    var draft by remember { mutableStateOf(TextFieldValue(leafName(label.name), TextRange(0, leafName(label.name).length))) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    fun commit() {
        val full = nestedName(parentName(label.name), draft.text)
        if (full != label.name) {
            error = labelNameError(state.model.value.labels, full, label.id)
            if (error != null) return
            state.renameLabel(label.id, full)
        }
        onDone()
    }
    BackHandler(onBack = onDone)
    LaunchedEffect(Unit) { focus.requestFocus() }
    Box(
        contentAlignment = Alignment.CenterStart,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .fieldFrame(problem = error != null, shape = RoundedCornerShape(12.dp))
            .padding(horizontal = 10.dp),
    ) {
        BasicTextField(
            value = draft,
            onValueChange = {
                draft = it
                error = null
            },
            singleLine = true,
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = paper.text),
            cursorBrush = SolidColor(paper.accent),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { commit() }),
            modifier = Modifier
                .fillMaxWidth()
                .focusRequester(focus)
                .onFocusChanged { state ->
                    // leaving the field, not its first layout, keeps the name.
                    if (focused && !state.isFocused) commit()
                    focused = state.isFocused
                }
                .onPreviewKeyEvent { event ->
                    if (event.key == Key.Escape) {
                        if (event.type == KeyEventType.KeyDown) onDone()
                        true
                    } else {
                        false
                    }
                }
                .semantics {
                    contentDescription = "Name of ${label.name}"
                    error?.let { this.error(it) }
                },
        )
        FieldErrorBubble(error)
    }
}

// A tag that names no label: dimmed, as the tag is written, the whole row a button that makes it a
// label, marked with + where a label's mark would be; the label's own row takes its place once made.
@Composable
private fun LabelListTagRow(tag: UnlabeledTag, indent: Dp, onMake: () -> Unit) {
    val ring = paper.border
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 64.dp)
            .rowHighlight()
            .clickable(onClickLabel = "Make label", onClick = onMake)
            .semantics(mergeDescendants = true) { contentDescription = "Tag ${tag.tag}, no label yet" }
            .padding(start = 16.dp + indent, end = 20.dp),
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier.size(36.dp).drawBehind {
                drawCircle(
                    ring,
                    radius = size.minDimension / 2 - 1.dp.toPx(),
                    style = Stroke(width = 1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx()))),
                )
            },
        ) {
            Icon(Icons.Outlined.Add, contentDescription = null, tint = paper.accentStrong, modifier = Modifier.size(18.dp))
        }
        Text(
            "#${tag.tag}",
            color = paper.textSecondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(start = 4.dp),
        )
        Text("Make label", color = paper.accentStrong, style = MaterialTheme.typography.labelLarge)
    }
}

// The new label editor in a sheet: Create makes the label; Cancel, Back or a swipe away drops it.
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewLabelSheet(state: MailState, labels: List<GmailLabel>, onDismiss: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = paper.card,
        dragHandle = { BottomSheetDefaults.DragHandle() },
    ) {
        Box(Modifier.padding(bottom = 24.dp)) {
            LabelEditor(
                label = null,
                labels = labels,
                allLabels = { state.model.value.labels },
                onCancel = onDismiss,
                onSave = { fullName, color ->
                    state.createLabel(fullName, color)
                    onDismiss()
                },
            )
        }
    }
}

// A label row's switch with its caption presses and highlights in a rounded shape, as the theme choices do.
private val COMPACT_SWITCH_SHAPE = RoundedCornerShape(14.dp)

@Composable
private fun CompactSwitch(caption: String, description: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clip(COMPACT_SWITCH_SHAPE)
            .rowHighlight(COMPACT_SWITCH_SHAPE)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .semantics { contentDescription = description }
            .padding(horizontal = 4.dp, vertical = 6.dp),
    ) {
        Switch(
            checked = checked,
            onCheckedChange = null,
            colors = SwitchDefaults.colors(checkedTrackColor = paper.accent, checkedThumbColor = paper.onAccent),
        )
        Text(caption, style = MaterialTheme.typography.labelSmall, color = paper.textSecondary)
    }
}

/** A settings card: rounded, raised a little off the page, its rows inside. */
@Composable
fun SettingsCard(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(22.dp))
            .background(paper.card),
    ) { content() }
}
