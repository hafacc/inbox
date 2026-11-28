package cc.hafa.inbox.notify

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import cc.hafa.inbox.core.notify.notificationTag
import cc.hafa.inbox.core.notify.todoIdOf

private const val DONE = "done:"
private const val SNOOZE = "snooze:"

/**
 * Runs a notification's Done and Snooze without opening the app, handing each to
 * [NotificationActionWorker] with the time to set up the account's mail and save what it needs.
 */
class NotificationActions : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val threadId = intent.getStringExtra(Notifier.EXTRA_THREAD_ID) ?: return
        val action = intent.action.orEmpty()
        val tag = if (todoIdOf(threadId) != null) threadId else notificationTag(threadId)
        Notifier.cancel(context, tag)
        if (action.startsWith(SNOOZE)) {
            NotificationActionWorker.snooze(context, threadId, tag, intent.getLongExtra(Notifier.EXTRA_SNOOZE_AT, 0L))
        } else {
            NotificationActionWorker.done(context, threadId, tag)
        }
    }

    companion object {
        private fun intent(context: Context, action: String, threadId: String) =
            Intent(context, NotificationActions::class.java)
                .setAction(action + threadId)
                .putExtra(Notifier.EXTRA_THREAD_ID, threadId)

        /** The intent the Done button sends. */
        fun donePendingIntent(context: Context, threadId: String): PendingIntent =
            PendingIntent.getBroadcast(context, 0, intent(context, DONE, threadId), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        /** The intent the Snooze button sends, snoozing until [at]. */
        fun snoozePendingIntent(context: Context, threadId: String, at: Long): PendingIntent =
            PendingIntent.getBroadcast(
                context,
                0,
                intent(context, SNOOZE, threadId).putExtra(Notifier.EXTRA_SNOOZE_AT, at),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
    }
}
