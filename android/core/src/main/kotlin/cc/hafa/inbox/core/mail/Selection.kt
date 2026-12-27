package cc.hafa.inbox.core.mail

import cc.hafa.inbox.core.label.threadCategory
import cc.hafa.inbox.core.todo.LabelTags
import cc.hafa.inbox.core.todo.TagChoice

// Selecting several threads in a list and acting on them together; the same rules as web's
// shared/src/selection.ts, pinned by shared/testdata/selection-fixtures.json.

/** A selected thread's snooze status where it is listed. */
enum class SelectedStatus {
    /** snoozed (or listed in Snoozed) */
    SNOOZED,

    /** its snooze ended */
    LAPSED,

    /** not snoozed */
    NONE,
}

/** A selected thread as the selection bar's actions see it. */
data class SelectedThread(
    /** Gmail thread id */
    val id: String,
    /** the labels of all its messages */
    val labelIds: List<String>,
    /** its snooze status where it is listed */
    val status: SelectedStatus,
)

/** A toggle the bar offers for the whole set: what it does, and the threads it changes. */
data class SetToggle(
    /** whether it turns the state on (pin, mark unread, report spam) rather than off */
    val on: Boolean,
    /** the threads it changes */
    val ids: List<String>,
)

/** What each of the selection bar's actions does to the selected threads. */
data class SelectionPlan(
    /** threads Done takes out of the inbox */
    val done: List<String>,
    /** snoozed threads Wake now brings back */
    val wake: List<String>,
    /** Pin: pins the unpinned ones, or unpins all when every one is pinned */
    val pin: SetToggle,
    /** Mark read: reads the unread ones, or marks all unread when none is */
    val unread: SetToggle,
    /** Spam: reports the ones not in spam, or takes all out when every one is */
    val spam: SetToggle,
)

/** A selected todo as the selection bar's actions see it. */
data class SelectedTodo(
    /** todo id */
    val id: String,
    /** whether it is done */
    val done: Boolean,
    /** whether it is pinned */
    val pinned: Boolean,
)

/** Pin across selected threads and todos together, and what it changes in each. */
data class MixedPin(
    /** whether it pins (some thread or todo isn't pinned) rather than unpins */
    val on: Boolean,
    /** the threads it changes */
    val threads: List<String>,
    /** the todos it changes */
    val todos: List<String>,
)

/** Delete across selected threads and todos together, and what it changes in each. */
data class MixedDelete(
    /** whether it moves the threads out of the trash to the inbox (every one is there and no todo is selected) rather than deleting */
    val untrash: Boolean,
    /** the threads it moves to the trash, or out of it */
    val threads: List<String>,
    /** the todos it deletes */
    val todos: List<String>,
)

/** What Done, Snooze, Pin and Delete do to selected todos, beside the selected threads. */
data class TodoSelectionPlan(
    /** todos Done marks done */
    val done: List<String>,
    /** todos Snooze snoozes */
    val snooze: List<String>,
    /** Pin across threads and todos */
    val pin: MixedPin,
    /** Delete across threads and todos */
    val delete: MixedDelete,
)

/** Whether every, some or none of the selected threads carry a label. */
enum class LabelState {
    /** every one */
    ALL,

    /** some */
    SOME,

    /** none */
    NONE,
}

/** One label's state across the selected threads, and what choosing it changes. */
data class LabelChoice(
    /** whether every, some or none of the threads carry it */
    val state: LabelState,
    /** threads choosing it adds it to */
    val add: List<String>,
    /** threads choosing it removes it from */
    val remove: List<String>,
)

/** An action the selection bar applies to every selected thread. */
enum class SetAction {
    /** Done */
    DONE,

    /** Snooze */
    SNOOZE,

    /** Wake now */
    WAKE,

    /** Pin or unpin */
    PIN,

    /** Mark read or unread */
    UNREAD,

    /** Report spam or not spam */
    SPAM,

    /** add or remove a label */
    LABEL,

    /** move to a category */
    CATEGORY,
}

// every action ends the selection but Label, whose sheet ends it on closing once anything changed.
private val KEEPS = setOf(SetAction.LABEL)

/** Select [id], or unselect it when it already is; a newly selected id goes last. */
fun toggleSelected(selected: List<String>, id: String): List<String> =
    if (id in selected) selected - id else selected + id

/**
 * Shift-click: select every id from [anchor] to [id] in list [order], keeping what was selected.
 * Without an anchor in the list, or with [id] not in it, it toggles [id] alone.
 */
fun selectRange(selected: List<String>, order: List<String>, anchor: String?, id: String): List<String> {
    val from = if (anchor == null) -1 else order.indexOf(anchor)
    val to = order.indexOf(id)
    return if (from == -1 || to == -1) {
        toggleSelected(selected, id)
    } else {
        val range = order.subList(minOf(from, to), maxOf(from, to) + 1)
        selected + range.filterNot { it in selected }
    }
}

/**
 * pick row [key] of a selected bundle open in the list, whose rows there are [bundleRows] in list order: the bundle is
 * unselected by the caller, and its other rows are selected in its place, after what already was.
 */
fun pickInBundle(selected: List<String>, bundleRows: List<String>, key: String): List<String> =
    selected.filter { it != key } + bundleRows.filter { it != key && it !in selected }

/** The selected ids still shown in the list, in the order they were selected. */
fun keepShown(selected: List<String>, shown: Collection<String>): List<String> {
    val listed = shown.toSet()
    return selected.filter { it in listed }
}

/**
 * whether the selection ends once [action] is applied to it (true), or stays: every action ends it,
 * but Label stays for more choices while its sheet is open, and the sheet ends it on closing.
 */
fun clearsSelection(action: SetAction): Boolean = action !in KEEPS

/** What each of the selection bar's actions would do to [threads]. */
fun selectionPlan(threads: List<SelectedThread>): SelectionPlan {
    val unpinned = threads.filterNot { Labels.STARRED in it.labelIds }
    val unread = threads.filter { Labels.UNREAD in it.labelIds }
    val notSpam = threads.filterNot { Labels.SPAM in it.labelIds }
    val all = threads.map { it.id }
    return SelectionPlan(
        done = notSpam.filter { Labels.INBOX in it.labelIds || it.status != SelectedStatus.NONE }.map { it.id },
        wake = threads.filter { it.status == SelectedStatus.SNOOZED }.map { it.id },
        pin = if (unpinned.isNotEmpty()) SetToggle(true, unpinned.map { it.id }) else SetToggle(false, all),
        unread = if (unread.isNotEmpty()) SetToggle(false, unread.map { it.id }) else SetToggle(true, all),
        spam = if (notSpam.isNotEmpty()) SetToggle(true, notSpam.map { it.id }) else SetToggle(false, all),
    )
}

/** [labelId] across [threads]; choosing it adds it to all unless all carry it, then removes it. */
fun labelChoice(threads: List<SelectedThread>, labelId: String): LabelChoice {
    val carrying = threads.filter { labelId in it.labelIds }
    return when {
        threads.isNotEmpty() && carrying.size == threads.size -> LabelChoice(LabelState.ALL, emptyList(), carrying.map { it.id })
        else -> LabelChoice(
            if (carrying.isEmpty()) LabelState.NONE else LabelState.SOME,
            threads.filterNot { labelId in it.labelIds }.map { it.id },
            emptyList(),
        )
    }
}

/** The category every one of [threads] is in, or null when they differ (or none is given). */
fun selectionCategory(threads: List<SelectedThread>): String? =
    threads.map { threadCategory(it.labelIds) }.toSet().singleOrNull()

/**
 * What Done, Snooze, Pin and Delete do to [todos] selected with [threads]; Done and Snooze leave a
 * done todo alone, while Pin takes it as it takes an archived thread. Delete moves the threads not in the trash there and deletes every todo; with
 * every thread in the trash and no todo it moves them back to the inbox instead.
 */
fun todoSelectionPlan(threads: List<SelectedThread>, todos: List<SelectedTodo>): TodoSelectionPlan {
    val openIds = todos.filterNot { it.done }.map { it.id }
    val unpinnedThreads = threads.filterNot { Labels.STARRED in it.labelIds }.map { it.id }
    val unpinnedTodos = todos.filterNot { it.pinned }.map { it.id }
    val pin = if (unpinnedThreads.isNotEmpty() || unpinnedTodos.isNotEmpty()) {
        MixedPin(true, unpinnedThreads, unpinnedTodos)
    } else {
        MixedPin(false, threads.map { it.id }, todos.map { it.id })
    }
    val untrashed = threads.filterNot { Labels.TRASH in it.labelIds }
    val delete = if (threads.isNotEmpty() && untrashed.isEmpty() && todos.isEmpty()) {
        MixedDelete(true, threads.map { it.id }, emptyList())
    } else {
        MixedDelete(false, untrashed.map { it.id }, todos.map { it.id })
    }
    return TodoSelectionPlan(done = openIds, snooze = openIds, pin = pin, delete = delete)
}

/** Whether every one of [shown] is selected (and there is at least one). */
fun allSelected(selected: List<String>, shown: List<String>): Boolean =
    shown.isNotEmpty() && shown.all { it in selected }

/** Select all: every one of [shown], in list order; or none when all already are. */
fun selectAll(selected: List<String>, shown: List<String>): List<String> =
    if (allSelected(selected, shown)) emptyList() else shown.toList()

/** An action the selection bar can offer, in bar order. */
enum class SelectionAction {
    /** Wake now */
    WAKE,

    /** Snooze */
    SNOOZE,

    /** Pin or unpin */
    PIN,

    /** add or remove labels */
    LABEL,

    /** move to a label */
    MOVE,

    /** move to a category */
    CATEGORY,

    /** mark read or unread */
    READ,

    /** report spam or not spam */
    SPAM,

    /** move to the inbox (threads neither in it nor snoozed) */
    INBOX,

    /** delete, or move to the inbox from the trash */
    DELETE,

    /** Done */
    DONE,
}

// In bar order.
private val THREAD_ACTIONS = listOf(
    SelectionAction.WAKE,
    SelectionAction.SNOOZE,
    SelectionAction.PIN,
    SelectionAction.LABEL,
    SelectionAction.MOVE,
    SelectionAction.CATEGORY,
    SelectionAction.READ,
    SelectionAction.SPAM,
    SelectionAction.DELETE,
    SelectionAction.INBOX,
    SelectionAction.DONE,
)
private val TODO_ACTIONS = listOf(SelectionAction.SNOOZE, SelectionAction.PIN, SelectionAction.LABEL, SelectionAction.DELETE, SelectionAction.DONE)

/**
 * The actions the selection bar offers for [threads] selected threads and [todos] selected todos:
 * each kind's own, or only those both support when the selection mixes them. Whether one is shown
 * also depends on the rows (Wake needs a snoozed thread; see [selectionPlan]).
 */
fun selectionActions(threads: Int, todos: Int): List<SelectionAction> = when {
    threads > 0 && todos > 0 -> THREAD_ACTIONS.filter { it in TODO_ACTIONS }
    threads > 0 -> THREAD_ACTIONS
    todos > 0 -> TODO_ACTIONS
    else -> emptyList()
}

/** Done and Move to inbox across selected threads ([inboxPlan]), as the web's `selectionInboxPlan`. */
fun selectionInboxPlan(threads: List<SelectedThread>): InboxPlan =
    inboxPlan(threads.map { it.id to FilteredThread(it.labelIds, it.status == SelectedStatus.SNOOZED) })

/** an action the selection's bottom bar offers on a phone. */
enum class SelectionBarAction {
    /** Done */
    DONE,

    /** move to the inbox */
    INBOX,

    /** snooze */
    SNOOZE,

    /** wake now */
    WAKE,

    /** pin or unpin */
    PIN,

    /** change labels (a todo's tags) */
    LABEL,

    /** mark read or unread */
    READ,

    /** report spam or not spam */
    SPAM,

    /** delete, or move to the inbox from the trash */
    DELETE,
}

/** the selection's actions on a phone's bottom bar: its slots, then its More sheet. */
data class SelectionBar(
    /** the slots, left to right: Done (or Move to inbox), Snooze (or Wake now), Pin, Label */
    val bar: List<SelectionBarAction>,
    /** the More sheet, top to bottom: a Done or Snooze the bar has no slot for, Mark read, Spam, Delete */
    val more: List<SelectionBarAction>,
)

// the More sheet's order, top to bottom.
private val BAR_MORE = listOf(
    SelectionBarAction.DONE,
    SelectionBarAction.SNOOZE,
    SelectionBarAction.READ,
    SelectionBarAction.SPAM,
    SelectionBarAction.DELETE,
)

/**
 * where the phone's bottom bar puts each of [available] (the actions that would change
 * something), the same for threads, todos or both: its slots hold Done, Snooze, Pin and Label,
 * Move to inbox taking Done's slot and Wake now Snooze's wherever they apply, and a slot whose
 * action is missing drops out; Mark read, Spam and Delete go in its More sheet, after a Done or
 * Snooze so displaced. Web's `selectionBar` is the same.
 */
fun selectionBar(available: Collection<SelectionBarAction>): SelectionBar {
    val first = when {
        SelectionBarAction.INBOX in available -> SelectionBarAction.INBOX
        SelectionBarAction.DONE in available -> SelectionBarAction.DONE
        else -> null
    }
    val second = when {
        SelectionBarAction.WAKE in available -> SelectionBarAction.WAKE
        SelectionBarAction.SNOOZE in available -> SelectionBarAction.SNOOZE
        else -> null
    }
    val bar = listOfNotNull(
        first,
        second,
        SelectionBarAction.PIN.takeIf { it in available },
        SelectionBarAction.LABEL.takeIf { it in available },
    )
    return SelectionBar(bar, BAR_MORE.filter { it in available && it !in bar })
}

/** one label chosen for selected threads and todos together: its state across them, and what choosing it writes. */
data class SelectionLabelChoice(
    /** whether every thread carries it and every todo's text names it, some do, or none */
    val state: LabelState,
    /** the threads choosing it puts it on */
    val add: List<String>,
    /** the threads choosing it takes it off */
    val remove: List<String>,
    /** each todo id whose text changes, with its new text */
    val todoEdits: List<Pair<String, String>>,
    /** whether there are todos and the label's name can't be a tag, so they keep their text */
    val untaggable: Boolean,
)

/**
 * the label [labelId] named [labelName] across [threads] (Gmail labels) and [todos] (id to text, a
 * `#tag` naming it): checked when every thread carries it and every todo's text names it, when
 * choosing it takes it off all of them; otherwise it goes on those without it, threads and todos
 * alike, todos that all name it already keeping their text ([labelChoice], [LabelTags.tagChoice]).
 * When its name can't be a tag the todos keep their text and the threads alone decide.
 */
fun selectionLabelChoice(threads: List<SelectedThread>, todos: List<Pair<String, String>>, labelId: String, labelName: String): SelectionLabelChoice {
    val threadChoice = labelChoice(threads, labelId)
    val tagChoice = LabelTags.tagChoice(todos, labelName)
    val untaggable = tagChoice.untaggable
    // todos that can't take the label count for nothing: the threads alone say how it reads.
    val tagged = if (untaggable) 0 else todos.size
    val threadsAll = threads.isEmpty() || threadChoice.state == LabelState.ALL
    val todosAll = tagged == 0 || tagChoice.state == TagChoice.LabelState.ALL
    return if (threads.size + tagged > 0 && threadsAll && todosAll) {
        SelectionLabelChoice(LabelState.ALL, emptyList(), threadChoice.remove, tagChoice.edits, untaggable)
    } else {
        val none = threadChoice.state == LabelState.NONE && tagChoice.state == TagChoice.LabelState.NONE
        SelectionLabelChoice(
            if (none) LabelState.NONE else LabelState.SOME,
            threadChoice.add,
            emptyList(),
            if (todosAll) emptyList() else tagChoice.edits,
            untaggable,
        )
    }
}

/** what the selection's bars offer, and how its toggles read. */
data class SelectionOffer(
    /** the actions that would change something, as [selectionBar] places them */
    val available: List<SelectionBarAction>,
    /** whether Pin pins (rather than unpins) */
    val pinOn: Boolean,
    /** whether Mark read marks unread (rather than read) */
    val unreadOn: Boolean,
    /** whether Spam reports spam (rather than taking it out) */
    val spamOn: Boolean,
    /** whether Delete moves threads out of the trash to the inbox */
    val untrash: Boolean,
)

/**
 * what the selection offers for [threads] and [todos] (a selected bundle's loaded ones among them):
 * threads and todos together get what both take ([selectionActions]), and each action only where it
 * would change one of them. Pin pins when something isn't pinned, or [bundlePins] (a selected
 * bundle's Pin all would pin, as when Gmail has more of it than were fetched).
 */
fun selectionOffer(threads: List<SelectedThread>, todos: List<SelectedTodo>, bundlePins: Boolean): SelectionOffer {
    val offered = selectionActions(threads.size, todos.size)
    val plan = selectionPlan(threads)
    val todoPlan = todoSelectionPlan(threads, todos)
    val inbox = selectionInboxPlan(threads)
    val shown = mapOf(
        SelectionBarAction.DONE to (SelectionAction.DONE in offered && (inbox.done.isNotEmpty() || todoPlan.done.isNotEmpty())),
        SelectionBarAction.INBOX to (SelectionAction.INBOX in offered && inbox.inbox.isNotEmpty()),
        SelectionBarAction.SNOOZE to (SelectionAction.SNOOZE in offered && (threads.isNotEmpty() || todoPlan.snooze.isNotEmpty())),
        SelectionBarAction.WAKE to (SelectionAction.WAKE in offered && plan.wake.isNotEmpty()),
        SelectionBarAction.PIN to (SelectionAction.PIN in offered && (todoPlan.pin.threads.isNotEmpty() || todoPlan.pin.todos.isNotEmpty())),
        SelectionBarAction.LABEL to (SelectionAction.LABEL in offered),
        SelectionBarAction.READ to (SelectionAction.READ in offered),
        SelectionBarAction.SPAM to (SelectionAction.SPAM in offered),
        SelectionBarAction.DELETE to (SelectionAction.DELETE in offered && (todoPlan.delete.threads.isNotEmpty() || todoPlan.delete.todos.isNotEmpty())),
    )
    return SelectionOffer(
        available = SelectionBarAction.entries.filter { shown[it] == true },
        pinOn = todoPlan.pin.on || bundlePins,
        unreadOn = plan.unread.on,
        spamOn = plan.spam.on,
        untrash = todoPlan.delete.untrash,
    )
}
