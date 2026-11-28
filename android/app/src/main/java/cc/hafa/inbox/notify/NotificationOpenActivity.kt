package cc.hafa.inbox.notify

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import cc.hafa.inbox.InboxApplication
import cc.hafa.inbox.MainActivity
import cc.hafa.inbox.core.compose.ComposeKind

/**
 * Where a notification's tap and Reply land: not exported, so only this app's notifications can
 * ask to open a thread with an answer started. It hands the request to the app and brings up
 * [MainActivity], which takes no such request from its own intent.
 */
class NotificationOpenActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as InboxApplication
        val threadId = intent.getStringExtra(Notifier.EXTRA_THREAD_ID)
        if (threadId != null) {
            val answer = intent.getStringExtra(Notifier.EXTRA_ANSWER)?.let { name -> ComposeKind.entries.firstOrNull { it.name == name } }
            app.openFromNotification(threadId, answer, intent.getStringExtra(Notifier.EXTRA_MESSAGE_ID).orEmpty())
        }
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP))
        finish()
    }
}
