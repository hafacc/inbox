package cc.hafa.inbox.core.send

/** one way to send: its [label] and whether it marks the thread [done]. */
data class SendChoice(
    /** what its button or menu row says */
    val label: String,
    /** whether it marks the thread done as it sends */
    val done: Boolean,
)

/** what a composer offers: Send's own action, the menu's other one, and how scheduling starts. */
data class SendChoices(
    /** what Send does */
    val primary: SendChoice,
    /** the other way, in the menu beside Send; null for a new message */
    val other: SendChoice?,
    /** whether a scheduled send marks the thread done until changed; null when it can't (a new message) */
    val scheduleDone: Boolean?,
)

/**
 * "Send & done": a reply, or a forward within a thread, can send and mark its thread done (archive
 * it, as Done does) in one step. Send does what the "Send marks the thread done" setting says, and
 * the menu beside it offers the other; scheduling marks the thread done when the menu's "Mark the
 * thread done" is on, which starts as the setting. A new message only ever sends. Port of
 * `shared/src/send-done.ts`; fixtures in `shared/testdata/send-done-fixtures.json`.
 */
object SendDone {
    /** plain Send's label. */
    const val SEND_LABEL = "Send"

    /** the label of sending and marking the thread done. */
    const val SEND_DONE_LABEL = "Send & done"

    /** the label of the schedule menu's choice to mark the thread done when the message is scheduled. */
    const val SCHEDULE_DONE_LABEL = "Mark the thread done"

    /** what a composer's Send and its menu do: [inThread] for a reply or a forward within a thread, [sendMarksDone] the setting. */
    fun choices(inThread: Boolean, sendMarksDone: Boolean): SendChoices {
        val send = SendChoice(SEND_LABEL, done = false)
        val sendDone = SendChoice(SEND_DONE_LABEL, done = true)
        return when {
            !inThread -> SendChoices(send, null, null)
            sendMarksDone -> SendChoices(sendDone, send, true)
            else -> SendChoices(send, sendDone, false)
        }
    }
}
