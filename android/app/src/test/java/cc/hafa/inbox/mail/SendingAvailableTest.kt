package cc.hafa.inbox.mail

import android.app.Application
import cc.hafa.inbox.core.gmail.HttpResponse
import cc.hafa.inbox.core.gmail.HttpTransport
import cc.hafa.inbox.core.gmail.RateGate
import cc.hafa.inbox.core.gmail.TokenSource
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.pgp.RecoveryKdf
import cc.hafa.inbox.core.pgp.RecoverySealed
import cc.hafa.inbox.core.pgp.generateKeyPair
import cc.hafa.inbox.data.AccountSettings
import cc.hafa.inbox.data.PgpKeyEntity
import cc.hafa.inbox.pgp.KeyCache
import cc.hafa.inbox.pgp.PgpRecord
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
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

/** a draft reaches Gmail only once it is known whether encryption is available, and then encrypted. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class SendingAvailableTest {
    private val context: Application = RuntimeEnvironment.getApplication()
    private val uploads = CopyOnWriteArrayList<String>()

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

    private val gmail = HttpTransport { method, url, _, body ->
        val path = url.substringAfter("/users/me").substringBefore("?")
        when {
            path.startsWith("/drafts") && method == "POST" -> {
                uploads += uploadedMessage(body.orEmpty())
                HttpResponse(200, """{"id":"d${uploads.size}","message":{"id":"dm${uploads.size}","threadId":"td"}}""")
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

    private fun settle() = repeat(POLLS) {
        ShadowLooper.idleMainLooper()
        Thread.sleep(POLL_MS)
    }

    private fun field(owner: Any, name: String): Any? =
        owner.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(owner)

    @Suppress("UNCHECKED_CAST")
    private fun <T> flowOf(owner: Any, name: String): MutableStateFlow<T> = field(owner, name) as MutableStateFlow<T>

    @Test
    fun `a draft waits until encryption's availability is known, then goes encrypted`() {
        val available = MutableStateFlow<Boolean?>(null)
        var clock = 0L
        val state = MailState(
            context = context,
            uid = "available-test",
            email = "me@example.com",
            tokens = Tokens,
            firestore = FirebaseFirestore.getInstance(),
            onPendingChanges = {},
            onNotificationDoneFailed = {},
            focusOn = MutableStateFlow(false),
            transport = gmail,
            gate = RateGate(now = { clock }, sleep = { clock += it }),
            encryptionAvailable = available,
        )
        settle()
        val sending = state.sending
        val own = generateKeyPair(ADDRESS, "Me")
        val bob = generateKeyPair(BOB, "Bob")
        val record = PgpRecord(own.publicKey, emptyList(), RecoverySealed("", "", RecoveryKdf("argon2id", 0, 0, 0)))
        flowOf<AccountSettings>(sending.account, "state").value = AccountSettings(address = ADDRESS, pgp = record, loaded = true)
        flowOf<Boolean?>(sending.account, "firstReadState").value = true
        flowOf<Boolean?>(sending.outbox, "firstReadState").value = true
        flowOf<String?>(sending.encryption, "unlockedKey").value = own.privateKey
        val keys = field(sending.encryption.directory, "cache") as KeyCache
        runBlocking { keys.put(PgpKeyEntity(BOB, bob.publicKey, "wkd", System.currentTimeMillis(), 0L)) }
        sending.composeNew(listOf(Person("Bob", BOB)))
        settle()
        val session = checkNotNull(sending.composer.value) { "no composer opened" }
        sending.autosave(session, session.content().copy(from = Person("Me", ADDRESS), subject = "Hi", markdown = "secret"))
        settle()
        assertTrue("uploaded while unknown: ${uploads.size}", uploads.isEmpty())
        available.value = true
        settle()
        assertTrue("nothing uploaded once known", uploads.isNotEmpty())
        assertTrue("uploaded in the clear", uploads.all { "multipart/encrypted" in it && "secret" !in it })
    }

    private companion object {
        const val POLLS = 80
        const val POLL_MS = 25L
        const val ADDRESS = "me@hafa.cc"
        const val BOB = "bob@example.net"
    }
}
