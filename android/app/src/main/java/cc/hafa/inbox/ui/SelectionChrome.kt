package cc.hafa.inbox.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.unit.dp
import cc.hafa.inbox.core.mail.ActSource
import cc.hafa.inbox.core.mail.ListEvent
import cc.hafa.inbox.core.mail.MailModel
import cc.hafa.inbox.core.mail.SelectedThread
import cc.hafa.inbox.core.mail.SelectedTodo
import cc.hafa.inbox.core.mail.SelectionAction
import cc.hafa.inbox.core.mail.SelectionBarAction
import cc.hafa.inbox.core.mail.SelectionOffer
import cc.hafa.inbox.core.mail.SetAction
import cc.hafa.inbox.core.mail.SweptThread
import cc.hafa.inbox.core.mail.bundleUnpinsAll
import cc.hafa.inbox.core.mail.clearsSelection
import cc.hafa.inbox.core.mail.rowTodoId
import cc.hafa.inbox.core.mail.selectionInboxPlan
import cc.hafa.inbox.core.mail.selectionOffer
import cc.hafa.inbox.core.mail.selectionPlan
import cc.hafa.inbox.core.mail.todoRowKey
import cc.hafa.inbox.core.mail.todoSelectionPlan
import cc.hafa.inbox.core.snooze.SnoozeStatsSnapshot
import cc.hafa.inbox.core.todo.TodoState
import cc.hafa.inbox.data.TodoSnapshot
import cc.hafa.inbox.mail.ActOrigin
import cc.hafa.inbox.mail.ListCommands
import cc.hafa.inbox.mail.MailState
import cc.hafa.inbox.mail.SELECTION_KEY_ACTIONS
import cc.hafa.inbox.mail.selectedThreads
import cc.hafa.inbox.ui.theme.paper

/** the selection's open sheet (Snooze or Label), whether its More sheet is open, and whether the label sheet changed anything. */
@Stable
internal class SelectionSheets(sheet: SetAction?, more: Boolean, labelChanged: Boolean) {
    /** the open sheet: Snooze or Label */
    var sheet by mutableStateOf(sheet)

    /** whether the More sheet is open */
    var more by mutableStateOf(more)

    /** whether the label sheet changed anything since it opened */
    var labelChanged by mutableStateOf(labelChanged)

    /** open Snooze or Label. */
    fun open(action: SetAction) {
        labelChanged = false
        sheet = action
    }

    /** close every sheet. */
    fun close() {
        sheet = null
        more = false
    }

    companion object {
        /** keeps the sheets across rotation. */
        val Saver = listSaver<SelectionSheets, Any?>(
            save = { listOf(it.sheet?.name, it.more, it.labelChanged) },
            restore = { SelectionSheets((it[0] as String?)?.let(SetAction::valueOf), it[1] as Boolean, it[2] as Boolean) },
        )
    }
}

/** the selection's sheets, kept across rotation. */
@Composable
internal fun rememberSelectionSheets(): SelectionSheets = rememberSaveable(saver = SelectionSheets.Saver) { SelectionSheets(null, more = false, labelChanged = false) }

/** what the selection bar acts on: the selected rows' threads and todos, and every selected bundle's with them. */
internal class BarTarget(
    /** the selected rows' threads */
    val rowThreads: List<SelectedThread>,
    /** the selected rows' todos */
    val rowTodos: List<SelectedTodo>,
    /** the selected bundles, by label id */
    val bundles: List<String>,
    /** the rows' threads and the bundles' */
    val threads: List<SelectedThread>,
    /** the rows' todos and the bundles' */
    val todos: List<SelectedTodo>,
    /** whether a selected bundle's Pin all would pin */
    val bundlePins: Boolean,
) {
    /** how many items are selected, each thread and todo of a bundle counting */
    val count: Int get() = threads.size + todos.size

    /** what the selection's bars offer for it */
    val offer: SelectionOffer by lazy { selectionOffer(threads, todos, bundlePins) }

    /** whether Pin pins (rather than unpins): something selected isn't pinned, or a bundle's Pin all would */
    val pinOn: Boolean get() = offer.pinOn
}

/** what the selection bar acts on for the selected [rows] and [bundles]. */
internal fun barTarget(state: MailState, model: MailModel, todos: TodoSnapshot, rows: List<String>, bundles: List<String>): BarTarget {
    val rowThreads = model.selectedThreads(rows)
    val rowTodos = selectedTodos(todos, rows)
    val contents = bundles.associateWith(state::bundleContents)
    val bundleThreads = model.selectedThreads(contents.values.flatMap { it.threads })
    val bundleTodos = selectedTodos(todos, contents.values.flatMap { it.todos.map(::todoRowKey) })
    val threads = (rowThreads + bundleThreads).distinctBy { it.id }
    val allTodos = (rowTodos + bundleTodos).distinctBy { it.id }
    val bundlePins = contents.any { (labelId, held) ->
        val swept = held.threads.map { SweptThread(it, model.rowSummary(it)?.isPinned == true) }
        !bundleUnpinsAll(swept, held.todos.map { todos.get(it)?.pinned == true }, model.bundleHasMore(labelId))
    }
    return BarTarget(rowThreads, rowTodos, bundles, threads, allTodos, bundlePins)
}

/** the snooze sheet's title for the selection: how many threads, todos, or items of both. */
internal fun snoozeSelectionTitle(target: BarTarget): String {
    val threads = target.threads.size
    val todoCount = target.todos.size
    val count = threads + todoCount
    val noun = when {
        todoCount == 0 -> if (count == 1) "thread" else "threads"
        threads == 0 -> if (count == 1) "todo" else "todos"
        else -> "items"
    }
    return "Snooze $count $noun"
}

/** apply one of the selection bar's direct actions to every selected thread, todo and bundle it fits; each ends the selection. */
internal fun actOnSelection(state: MailState, target: BarTarget, action: SelectionBarAction) {
    val plan = selectionPlan(target.threads)
    val rowPlan = todoSelectionPlan(target.rowThreads, target.rowTodos)
    when (action) {
        SelectionBarAction.DONE -> state.doneSelection(
            selectionInboxPlan(target.rowThreads).done,
            rowPlan.done,
            target.bundles,
            ActOrigin.selection(SetAction.DONE),
        )
        SelectionBarAction.INBOX -> state.moveToInbox(selectionInboxPlan(target.threads).inbox, ActOrigin(ActSource.SELECTION, clearSelection = true))
        SelectionBarAction.WAKE -> {
            state.wakeAll(plan.wake)
            state.dispatch(ListEvent.ClearSelection)
        }
        SelectionBarAction.PIN -> state.pinSelection(
            target.rowThreads.map { it.id },
            target.rowTodos.filter { it.pinned != target.pinOn }.map { it.id },
            target.pinOn,
            target.bundles,
            ActOrigin.selection(SetAction.PIN),
        )
        SelectionBarAction.READ -> state.unreadSelection(plan.unread.ids, plan.unread.on, target.bundles, ActOrigin.selection(SetAction.UNREAD))
        SelectionBarAction.SPAM -> state.spamSelection(plan.spam.ids, plan.spam.on, target.bundles, ActOrigin.selection(SetAction.SPAM))
        SelectionBarAction.DELETE -> {
            val delete = rowPlan.delete
            state.deleteSelection(delete.threads, delete.untrash, delete.todos, target.bundles, ActOrigin(ActSource.SELECTION, clearSelection = true))
        }
        SelectionBarAction.SNOOZE, SelectionBarAction.LABEL -> Unit
    }
}

/** todos among the selected ids, as the selection bar's rules see them. */
private fun selectedTodos(todos: TodoSnapshot, ids: List<String>): List<SelectedTodo> =
    ids.mapNotNull { key -> rowTodoId(key)?.let(todos::get) }.map { SelectedTodo(it.id, it.state == TodoState.DONE, it.pinned) }

/** the action bar's slots and More sheet for [target]. */
internal fun selectionBarActions(target: BarTarget): SelectionActions =
    selectionBarActions(target.offer)

/** what a pick on the selection's action bar or More sheet does: Snooze and Label open their sheets, the rest act at once. */
internal fun selectionPicker(state: MailState, target: BarTarget, sheets: SelectionSheets): (BarAction) -> Unit = { picked ->
    when (val action = SelectionBarAction.valueOf(picked.id)) {
        SelectionBarAction.SNOOZE -> sheets.open(SetAction.SNOOZE)
        SelectionBarAction.LABEL -> sheets.open(SetAction.LABEL)
        else -> actOnSelection(state, target, action)
    }
}

/**
 * where the list's keys go: while bundles are selected (and no thread is open), an action key acts
 * as the selection bar's action does, on the selected rows and bundles alike, and only where the bar
 * offers it; every other key goes to the list.
 */
internal fun selectionKeys(state: MailState, sheets: SelectionSheets): (ListEvent<Nothing, Nothing>) -> Unit = { event ->
    val bundles = state.selectedBundles.value
    val model = state.model.value
    val command = (event as? ListEvent.Command)?.action
    if (command == null || bundles.isEmpty() || model.openId != null) {
        state.dispatch(event)
    } else {
        val target = barTarget(state, model, state.todos.snapshot.value, model.list.selection, bundles)
        val offered = selectionBarActions(target).let { it.bar + it.more }
        val wanted = SELECTION_KEY_ACTIONS[command]
        // done stands for Move to inbox where the bar offers that instead.
        val picked = offered.firstOrNull { it.id == wanted?.name }
            ?: offered.firstOrNull { wanted == SelectionAction.DONE && it.id == SelectionBarAction.INBOX.name }
        when {
            picked == null -> Unit
            // the bar's Mark read follows the selection; the keys say which.
            command == ListCommands.READ || command == ListCommands.UNREAD ->
                state.unreadSelection(target.threads.map { it.id }, command == ListCommands.UNREAD, target.bundles, ActOrigin.selection(SetAction.UNREAD))
            else -> selectionPicker(state, target, sheets)(picked)
        }
    }
}

/** the selection's More sheet, while it is open. */
@Composable
internal fun SelectionMoreSheet(state: MailState, count: Int, actions: List<BarAction>, onPick: (BarAction) -> Unit, sheets: SelectionSheets) {
    if (sheets.more) {
        ListMenu("selection-more", onEvent = state::dispatch)
        ActionSheet(title = "$count selected", actions = actions, onPick = onPick, onDismiss = { sheets.more = false })
    }
}

/** the selection's top bar, in the large title's place, sliding in from the top. */
@Composable
internal fun BoxScope.SelectionTopBarHost(visible: Boolean, count: Int, allSelected: Boolean, onClear: () -> Unit, onSelectAll: () -> Unit) {
    AnimatedVisibility(
        visible = visible,
        enter = slideInVertically(tween(BUTTONS_MS)) { -it } + fadeIn(tween(BUTTONS_MS)),
        exit = slideOutVertically(tween(BUTTONS_MS)) { -it } + fadeOut(tween(BUTTONS_MS)),
        modifier = Modifier.align(Alignment.TopCenter),
    ) {
        Box(Modifier.fillMaxWidth().shadow(4.dp).background(paper.card).statusBarsPadding()) {
            SelectionTopBar(count = count, allSelected = allSelected, onClear = onClear, onSelectAll = onSelectAll)
        }
    }
}

/** room at the top of the list for the selection's top bar while it shows, so the bar pushes the list down rather than covering it. */
@Composable
internal fun ColumnScope.SelectionTopSpace(visible: Boolean) {
    AnimatedVisibility(visible = visible, enter = expandVertically(tween(BUTTONS_MS)), exit = shrinkVertically(tween(BUTTONS_MS))) {
        Spacer(Modifier.fillMaxWidth().height(SELECTION_TOP_BAR_HEIGHT))
    }
}

/** the selection's Label and Snooze sheets; what they act on stays while they slide away after a pick that ends the selection. */
@Composable
internal fun SelectionSheets(
    state: MailState,
    model: MailModel,
    todos: TodoSnapshot,
    selection: List<String>,
    bundles: List<String>,
    selecting: Boolean,
    sheets: SelectionSheets,
    stats: SnoozeStatsSnapshot,
) {
    val sheetSelection = rememberLast(selection, selecting)
    val sheetBundles = rememberLast(bundles, selecting)
    val sheetShown = sheetSelection.isNotEmpty() || sheetBundles.isNotEmpty()
    val shownSheet = sheets.sheet.takeIf { sheetShown }
    ListMenu("selection-sheet", open = shownSheet == SetAction.LABEL || shownSheet == SetAction.CATEGORY || shownSheet == SetAction.SNOOZE, onEvent = state::dispatch)
    if (!sheetShown) return
    val target = barTarget(state, model, todos, sheetSelection, sheetBundles)
    when (sheets.sheet) {
        SetAction.LABEL, SetAction.CATEGORY -> LabelSheet(
            state = state,
            threads = target.threads,
            labels = model.userLabels,
            onDismiss = {
                sheets.sheet = null
                // the selection ends once the sheet closes, if anything changed.
                if (sheets.labelChanged) state.dispatch(ListEvent.ClearSelection)
                sheets.labelChanged = false
            },
            onAction = { action -> if (clearsSelection(action)) state.dispatch(ListEvent.ClearSelection) else sheets.labelChanged = true },
            todoIds = target.todos.map { it.id },
            bundles = target.bundles,
        )
        SetAction.SNOOZE -> SnoozeSheet(
            title = snoozeSelectionTitle(target),
            stats = stats,
            onDismiss = { sheets.sheet = null },
            onSnooze = { epoch, source, pickedKey ->
                state.snoozeSelection(
                    target.rowThreads.map { it.id },
                    todoSelectionPlan(emptyList(), target.rowTodos).snooze,
                    target.bundles,
                    epoch,
                    source,
                    pickedKey,
                    ActOrigin.selection(SetAction.SNOOZE),
                )
            },
        )
        else -> Unit
    }
}
