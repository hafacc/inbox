package cc.hafa.inbox.mail

import android.app.Application
import cc.hafa.inbox.core.gmail.HttpResponse
import cc.hafa.inbox.core.gmail.HttpTransport
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList

/** a Gmail draft's files stay in it when the composer closes before they have downloaded. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class SendingDraftFilesTest {
    private val context: Application = RuntimeEnvironment.getApplication()
    private val uploads = CopyOnWriteArrayList<String>()
    private val attachment = CompletableDeferred<Unit>()

    @Volatile private var attachmentFails = false

    private object Tokens : TokenSource {
        override suspend fun get(): String = "token"

        override fun invalidate() = Unit
    }

    @Before
    fun setUp() {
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

    private val draftJson =
        """{"id":"d1","message":{"id":"dm1","threadId":"","labelIds":["DRAFT"],"payload":{"mimeType":"multipart/mixed","headers":[""" +
            """{"name":"From","value":"me@example.com"},{"name":"To","value":"bob@example.net"},{"name":"Subject","value":"Report"}],"parts":[""" +
            """{"partId":"0","mimeType":"text/plain","body":{"size":2,"data":"aGk"}},""" +
            """{"partId":"1","mimeType":"application/pdf","filename":"report.pdf","headers":[""" +
            """{"name":"Content-Disposition","value":"attachment; filename=report.pdf"}],"body":{"size":3,"attachmentId":"a1"}}]}}}"""

    private val gmail = HttpTransport { method, url, _, body ->
        val path = url.substringAfter("/users/me").substringBefore("?")
        when {
            path.startsWith("/drafts/d1") && method == "PUT" -> {
                uploads += uploadedMessage(body.orEmpty())
                HttpResponse(200, """{"id":"d1","message":{"id":"dm2","threadId":"td"}}""")
            }
            path == "/drafts/d1" -> HttpResponse(200, draftJson)
            "/attachments/" in path && attachmentFails -> HttpResponse(400, """{"error":{"code":400,"message":"bad"}}""")
            "/attachments/" in path -> {
                attachment.await()
                HttpResponse(200, """{"size":3,"data":"YWJj"}""")
            }
            path == "/threads" -> HttpResponse(200, """{"threads":[]}""")
            path == "/profile" -> HttpResponse(200, """{"emailAddress":"me@example.com","historyId":"5"}""")
            path == "/labels" -> HttpResponse(200, """{"labels":[]}""")
            else -> HttpResponse(200, "{}")
        }
    }

    // the MIME message a draft upload carries: base64url in JSON, or as it is in a multipart upload.
    private fun uploadedMessage(body: String): String {
        val raw = Regex("\"raw\"\\s*:\\s*\"([^\"]*)\"").find(body)?.groupValues?.get(1) ?: return body
        return String(Base64.getUrlDecoder().decode(raw.trimEnd('=')))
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

    @Suppress("UNCHECKED_CAST")
    private fun <T> flowOf(owner: Any, name: String): MutableStateFlow<T> =
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(owner) as MutableStateFlow<T>

    @Test
    fun `closing before a file downloads keeps it in the draft`() {
        val state = build("draft-files-close-test")
        settle()
        val sending = state.sending
        flowOf<Boolean?>(sending.account, "firstReadState").value = true
        flowOf<Boolean?>(sending.outbox, "firstReadState").value = true
        MainScope().launch { sending.openDraft("d1") }
        settle()
        val session = checkNotNull(sending.composer.value) { "the draft didn't open" }
        assertEquals(1, session.fetching)
        sending.close(session)
        settle()
        attachment.complete(Unit)
        settle()
        val kept = runBlocking { sending.drafts.all() }.flatMap { draft -> draft.content.files.map { it.filename } }
        assertEquals(listOf("report.pdf"), kept)
        assertTrue("uploads without the file: ${uploads.size}", uploads.all { "report.pdf" in it })
    }

    @Test
    fun `a file that fails to download holds off saves until it loads`() {
        attachmentFails = true
        val state = build("draft-files-missing-test")
        settle()
        val sending = state.sending
        flowOf<Boolean?>(sending.account, "firstReadState").value = true
        flowOf<Boolean?>(sending.outbox, "firstReadState").value = true
        MainScope().launch { sending.openDraft("d1") }
        settle()
        val session = checkNotNull(sending.composer.value) { "the draft didn't open" }
        assertEquals(listOf("report.pdf"), session.missingFiles.map { it.file.filename })
        sending.autosave(session, session.content().copy(markdown = "edited"))
        settle()
        assertTrue("saved without the file", runBlocking { sending.drafts.all() }.isEmpty())
        attachmentFails = false
        attachment.complete(Unit)
        sending.retryFiles(session)
        settle()
        assertTrue(session.missingFiles.isEmpty())
        assertEquals(listOf("report.pdf"), session.files.map { it.filename })
        sending.close(session)
        settle()
        assertTrue("uploads without the file: ${uploads.size}", uploads.all { "report.pdf" in it })
    }

    private companion object {
        const val POLLS = 60
        const val POLL_MS = 25L
    }
}
