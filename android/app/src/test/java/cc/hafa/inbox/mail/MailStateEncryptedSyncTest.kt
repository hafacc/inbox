package cc.hafa.inbox.mail

import android.app.Application
import cc.hafa.inbox.core.gmail.GmailJson
import cc.hafa.inbox.core.gmail.GmailThread
import cc.hafa.inbox.core.gmail.HttpResponse
import cc.hafa.inbox.core.gmail.HttpTransport
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.mail.SyncState
import cc.hafa.inbox.core.pgp.LockState
import cc.hafa.inbox.core.pgp.generateKeyPair
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.io.IOException
import java.util.Base64
import java.util.Date
import java.util.concurrent.CopyOnWriteArrayList

/** an encrypted message that can't be read, or fetched, never stops the saved copy's sync. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class MailStateEncryptedSyncTest {
    private val context: Application = RuntimeEnvironment.getApplication()
    private val failures = CopyOnWriteArrayList<Throwable>()
    private var previousHandler: Thread.UncaughtExceptionHandler? = null

    @Volatile private var raw: () -> HttpResponse = { HttpResponse(200, "{}") }

    private object Tokens : TokenSource {
        override suspend fun get(): String = "token"

        override fun invalidate() = Unit
    }

    @Before
    fun setUp() {
        previousHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { _, error -> failures += error }
        if (FirebaseApp.getApps(context).isEmpty()) {
            FirebaseApp.initializeApp(
                context,
                FirebaseOptions.Builder()
                    .setApiKey("test-api-key")
                    .setApplicationId("1:1:android:1")
                    .setProjectId("test-project")
                    .build(),
            )
        }
    }

    @After
    fun tearDown() {
        Thread.setDefaultUncaughtExceptionHandler(previousHandler)
    }

    private val encryptedThread =
        """{"id":"t9","historyId":"9","messages":[{"id":"m9","threadId":"t9","labelIds":["INBOX"],"historyId":"9",""" +
            """"internalDate":"1000","snippet":"","payload":{"mimeType":"multipart/encrypted","headers":[""" +
            """{"name":"From","value":"Eve <eve@example.net>"},{"name":"Subject","value":"..."}],"parts":[]}}]}"""

    private val gmail = HttpTransport { _, url, _, _ ->
        val path = url.substringAfter("/users/me").substringBefore("?")
        when {
            path == "/history" -> HttpResponse(
                200,
                """{"historyId":"9","history":[{"id":"9","messagesAdded":[{"message":{"id":"m9","threadId":"t9","labelIds":["INBOX"]}}]}]}""",
            )
            path == "/threads" -> HttpResponse(200, """{"threads":[]}""")
            path == "/threads/t9" -> HttpResponse(200, encryptedThread)
            path == "/messages/m9" && "format=raw" in url -> raw()
            path == "/profile" -> HttpResponse(200, """{"emailAddress":"me@example.com","historyId":"5"}""")
            path == "/labels" -> HttpResponse(200, """{"labels":[]}""")
            else -> HttpResponse(200, "{}")
        }
    }

    private fun build(uid: String): MailState {
        var clock = 0L
        return MailState(
            context = context,
            uid = uid,
            email = "me@example.com",
            tokens = Tokens,
            firestore = FirebaseFirestore.getInstance(),
            onPendingChanges = {},
            onNotificationDoneFailed = {},
            focusOn = MutableStateFlow(false),
            transport = gmail,
            gate = RateGate(now = { clock }, sleep = { clock += it }),
        )
    }

    private fun settle() = repeat(POLLS) {
        ShadowLooper.idleMainLooper()
        Thread.sleep(POLL_MS)
    }

    private fun setField(owner: Any, name: String, value: Any?) {
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.set(owner, value)
    }

    @Suppress("UNCHECKED_CAST")
    private fun <T> flowOf(owner: Any, name: String): MutableStateFlow<T> =
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(owner) as MutableStateFlow<T>

    // unlock a key, mark the saved copy filled, and sync once: history brings the encrypted message.
    private fun syncWithEncryptedArrival(uid: String): MailState {
        val state = build(uid)
        settle()
        flowOf<String?>(state.encryption, "unlockedKey").value = generateKeyPair("me@example.com", "Me", Date()).privateKey
        setField(state.savedMail, "syncState", SyncState("5", filled = true))
        MainScope().launch { state.savedMail.sync() }
        settle()
        assertEquals(emptyList<Throwable>(), failures.toList())
        return state
    }

    private fun rawMessage(mime: String) =
        HttpResponse(200, """{"id":"m9","threadId":"t9","raw":"${Base64.getUrlEncoder().encodeToString(mime.toByteArray())}"}""")

    @Test
    fun `a Content-Type section number too big to read`() {
        raw = { rawMessage("From: eve@example.net\r\nContent-Type: multipart/encrypted; boundary=b; x*99999999999=1\r\n\r\n--b\r\n\r\nx\r\n--b--\r\n") }
        syncWithEncryptedArrival("encrypted-sync-hostile-test")
    }

    @Test
    fun `the connection dropping while the message is fetched`() {
        raw = { throw IOException("connection reset") }
        val state = syncWithEncryptedArrival("encrypted-sync-dropped-test")
        // unlocked, so it shows it couldn't load rather than asking to unlock.
        val thread = GmailJson.decodeFromString(GmailThread.serializer(), encryptedThread)
        val shown = runBlocking { state.encryption.reveal(thread) }["m9"]?.shown
        assertEquals(LockState.UNAVAILABLE, shown?.lock?.state)
    }

    private companion object {
        const val POLLS = 60
        const val POLL_MS = 25L
    }
}
