package cc.hafa.inbox.notify

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle
import cc.hafa.inbox.core.notify.notificationTag
import cc.hafa.inbox.core.notify.todoIdOf

private const val DONE = "done:"
private const val SNOOZE = "snooze:"
private const val COPY = "copy:"

/**
 * Runs a notification's Done, Snooze and Copy without opening the app, handing Done and Snooze to
 * [NotificationActionWorker] with the time to set up the account's mail and save what it needs.
 * Copy puts the sign-in code on the clipboard, marked sensitive, then marks the thread done as Done
 * does.
 */
class NotificationActions : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val threadId = intent.getStringExtra(Notifier.EXTRA_THREAD_ID) ?: return
        val action = intent.action.orEmpty()
        val tag = if (todoIdOf(threadId) != null) threadId else notificationTag(threadId)
        Notifier.cancel(context, tag)
        if (action.startsWith(COPY)) {
            copy(context, intent.getStringExtra(Notifier.EXTRA_CODE).orEmpty())
            if (intent.getBooleanExtra(Notifier.EXTRA_DONE, false)) NotificationActionWorker.done(context, threadId, tag)
        } else if (action.startsWith(SNOOZE)) {
            NotificationActionWorker.snooze(context, threadId, tag, intent.getLongExtra(Notifier.EXTRA_SNOOZE_AT, 0L))
        } else {
            NotificationActionWorker.done(context, threadId, tag)
        }
    }

    private fun copy(context: Context, code: String) {
        if (code.isEmpty()) return
        val clip = ClipData.newPlainText("Sign-in code", code)
        clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
    }

    companion object {
        private fun intent(context: Context, action: String, threadId: String) =
            Intent(context, NotificationActions::class.java)
                .setAction(action + threadId)
                .putExtra(Notifier.EXTRA_THREAD_ID, threadId)

        /** The intent the Done button sends. */
        fun donePendingIntent(context: Context, threadId: String): PendingIntent =
            PendingIntent.getBroadcast(context, 0, intent(context, DONE, threadId), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        /** The intent the Copy button sends, copying [code] and, when [done], marking the thread done. */
        fun copyPendingIntent(context: Context, threadId: String, code: String, done: Boolean): PendingIntent =
            PendingIntent.getBroadcast(
                context,
                0,
                intent(context, COPY, threadId).putExtra(Notifier.EXTRA_CODE, code).putExtra(Notifier.EXTRA_DONE, done),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )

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
