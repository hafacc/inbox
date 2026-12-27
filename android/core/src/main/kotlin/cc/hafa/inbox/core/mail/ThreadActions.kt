package cc.hafa.inbox.core.mail

// What an open thread offers, so every action a thread takes anywhere else is there too. Ported
// from threadActions in shared/src/view-filter.ts; both run shared/testdata/thread-action-fixtures.json.

/** An action an open thread offers. */
enum class ThreadAction {
    /** archive it */
    DONE,

    /** move it back to the inbox */
    INBOX,

    /** snooze it, or change its snooze time */
    SNOOZE,

    /** end its snooze now */
    WAKE,

    /** pin it */
    PIN,

    /** unpin it */
    UNPIN,

    /** add a todo to it */
    ADD_TODO,

    /** edit its todo */
    EDIT_TODO,

    /** change its labels */
    LABEL,

    /** mark it important */
    IMPORTANT,

    /** mark it not important */
    UNIMPORTANT,

    /** mark it read */
    READ,

    /** mark it unread */
    UNREAD,

    /** report it as spam */
    SPAM,

    /** take it out of spam */
    NOT_SPAM,

    /** move it to the trash */
    DELETE,

    /** take it out of the trash, back to the inbox */
    UNTRASH,

    /** make a filter for mail like it */
    FILTER,
}

/** The todo action an open thread offers. */
enum class ThreadTodoAction {
    /** add a todo */
    ADD,

    /** edit its todo */
    EDIT,
}

/**
 * The actions an open thread with [labelIds] offers, in order: Done or Move to inbox (see
 * [inboxAction]), Snooze, Wake now when [snoozed], Pin or Unpin, Label, Add or Edit todo ([todo],
 * null while todos are off), Mark important or not, Mark read or unread ([unread]), Report spam or
 * Not spam, Delete (Move to inbox from the trash), and Filter mail like this when [hasSender].
 */
fun threadActions(
    labelIds: List<String>,
    snoozed: Boolean,
    unread: Boolean,
    todo: ThreadTodoAction?,
    hasSender: Boolean,
): List<ThreadAction> = buildList {
    when (inboxAction(FilteredThread(labelIds, snoozed))) {
        InboxAction.DONE -> add(ThreadAction.DONE)
        InboxAction.INBOX -> add(ThreadAction.INBOX)
        null -> Unit
    }
    add(ThreadAction.SNOOZE)
    if (snoozed) add(ThreadAction.WAKE)
    add(if (Labels.STARRED in labelIds) ThreadAction.UNPIN else ThreadAction.PIN)
    add(ThreadAction.LABEL)
    when (todo) {
        ThreadTodoAction.ADD -> add(ThreadAction.ADD_TODO)
        ThreadTodoAction.EDIT -> add(ThreadAction.EDIT_TODO)
        null -> Unit
    }
    add(if (Labels.IMPORTANT in labelIds) ThreadAction.UNIMPORTANT else ThreadAction.IMPORTANT)
    add(if (unread) ThreadAction.READ else ThreadAction.UNREAD)
    add(if (Labels.SPAM in labelIds) ThreadAction.NOT_SPAM else ThreadAction.SPAM)
    add(if (Labels.TRASH in labelIds) ThreadAction.UNTRASH else ThreadAction.DELETE)
    if (hasSender) add(ThreadAction.FILTER)
}

/** Where a phone shows an open thread's actions. */
data class ThreadActionPlaces(
    /** the bottom bar's slots, left to right: Done or Move to inbox, Snooze, Pin or Unpin, Label */
    val bar: List<ThreadAction>,
    /** the bar's More sheet, top to bottom: Add or Edit todo, Mark read or unread, Report spam or Not spam, Delete or Move to inbox */
    val more: List<ThreadAction>,
    /** the marker beside the subject: Mark important or not */
    val marker: ThreadAction?,
    /** the line above the messages: Wake now and Filter mail like this */
    val line: List<ThreadAction>,
)

private val LINE_ACTIONS = setOf(ThreadAction.WAKE, ThreadAction.FILTER)

// the bottom bar's slots, left to right, and its More sheet's items, top to bottom.
private val BAR_ACTIONS = listOf(
    ThreadAction.DONE,
    ThreadAction.INBOX,
    ThreadAction.SNOOZE,
    ThreadAction.PIN,
    ThreadAction.UNPIN,
    ThreadAction.LABEL,
)
private val MORE_ACTIONS = listOf(
    ThreadAction.ADD_TODO,
    ThreadAction.EDIT_TODO,
    ThreadAction.READ,
    ThreadAction.UNREAD,
    ThreadAction.SPAM,
    ThreadAction.NOT_SPAM,
    ThreadAction.DELETE,
    ThreadAction.UNTRASH,
)

/**
 * Where a phone shows each of [actions] (from [threadActions]): Mark important as a marker beside
 * the subject, Wake now and Filter mail like this on the line above the messages, Done (Move to
 * inbox), Snooze, Pin (Unpin) and Label on the bottom bar, the selection's slots, and Add or Edit
 * todo, Mark read or unread, Report spam (Not spam) and Delete (Move to inbox from the trash) in
 * the bar's More sheet. Where Done has no place (spam, trash) the bar has one slot fewer.
 */
fun threadActionPlaces(actions: List<ThreadAction>): ThreadActionPlaces = ThreadActionPlaces(
    bar = BAR_ACTIONS.filter { it in actions },
    more = MORE_ACTIONS.filter { it in actions },
    marker = actions.firstOrNull { it == ThreadAction.IMPORTANT || it == ThreadAction.UNIMPORTANT },
    line = actions.filter { it in LINE_ACTIONS },
)

// what an email row offers beside its swipes, in order.
private val ROW_HOLD = listOf(
    ThreadAction.LABEL,
    ThreadAction.PIN,
    ThreadAction.UNPIN,
    ThreadAction.DELETE,
    ThreadAction.UNTRASH,
    ThreadAction.SPAM,
    ThreadAction.NOT_SPAM,
)

/**
 * what an email row offers of [actions] (from [threadActions]) beside its swipes, to screen
 * readers: Label, Pin or Unpin, Delete (Move to inbox from the trash) and Report spam (Not spam in
 * spam). Every other action is on its swipes, the open thread and the selection bar.
 */
fun rowHoldActions(actions: List<ThreadAction>): List<ThreadAction> = ROW_HOLD.filter { it in actions }
