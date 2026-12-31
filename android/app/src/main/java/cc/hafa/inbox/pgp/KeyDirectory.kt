package cc.hafa.inbox.pgp

import android.util.Log
import cc.hafa.inbox.core.compose.addressKey
import cc.hafa.inbox.core.pgp.keyFromAnswer
import cc.hafa.inbox.core.pgp.vksUrl
import cc.hafa.inbox.core.pgp.wkdUrls
import cc.hafa.inbox.core.runSuspendCatching
import cc.hafa.inbox.data.MailDao
import cc.hafa.inbox.data.PgpKeyEntity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI

private const val TAG = "KeyDirectory"
private const val DAY_MS = 24L * 60 * 60 * 1000
private const val FOUND_KEEP_MS = 7 * DAY_MS
private const val MISS_KEEP_MS = DAY_MS
private const val TIMEOUT_MS = 5_000
private const val MAX_ANSWER_BYTES = 256 * 1024

/** How long a send waits for a recipient's key lookup before going by the cache alone. */
const val SEND_LOOKUP_MS = 3_000L

/** Where a cached key came from, as the cache stores it. */
internal enum class KeySource(
    /** its name in the cache */
    val wire: String,
) {
    AUTOCRYPT("autocrypt"),
    WKD("wkd"),
    VKS("vks"),
}

/** What looking up an address gave: a key and where from, a definite "none", or no answer (offline, server trouble). */
internal sealed interface Answer {
    /** a key */
    data class Found(
        /** the armored key */
        val key: String,
        /** where it came from */
        val source: KeySource,
    ) : Answer

    /** no key, for sure */
    data object None : Answer

    /** couldn't tell */
    data object Unreachable : Answer
}

/** What a send can tell of a recipient's key within [SEND_LOOKUP_MS]. */
sealed interface KeyAnswer {
    /** a key, or null when there is none */
    data class Known(
        /** the armored key, or null */
        val key: String?,
    ) : KeyAnswer

    /** neither the lookup (offline, or too slow) nor the cache could tell */
    data object Unknown : KeyAnswer
}

/** The device's cache of recipients' keys. */
internal interface KeyCache {
    /** the cached entry for a lower-cased address, or null */
    suspend fun get(address: String): PgpKeyEntity?

    /** keep an entry */
    suspend fun put(entity: PgpKeyEntity)
}

// A lookup's key, and whether it vouches for it (false when offline with nothing cached).
private data class Looked(val key: String?, val known: Boolean)

/**
 * Recipients' OpenPGP keys (docs/pgp-contract.md "Looking up recipients' keys"): the device's
 * cache first, then WKD (advanced, then direct), then keys.openpgp.org. A found key is reused for
 * 7 days and a miss for 1 day; Autocrypt headers on incoming mail set a sender's key directly.
 * [known] holds what is known so far, address → armored key or null, for the composer's locks.
 */
class KeyDirectory internal constructor(
    private val cache: KeyCache,
    private val scope: CoroutineScope,
    private val fetcher: (suspend (String) -> Answer)? = null,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    /** A directory over the device's mail database. */
    constructor(dao: MailDao, scope: CoroutineScope) : this(
        object : KeyCache {
            override suspend fun get(address: String) = dao.pgpKeys(listOf(address)).firstOrNull()

            override suspend fun put(entity: PgpKeyEntity) = dao.putPgpKey(entity)
        },
        scope,
    )

    private val knownState = MutableStateFlow<Map<String, String?>>(emptyMap())
    private val pending = mutableMapOf<String, Deferred<Looked>>()
    private val locks = mutableMapOf<String, Mutex>()

    /** Lower-cased address → armored key (or null for none), for addresses looked up so far. */
    val known: StateFlow<Map<String, String?>> = knownState

    private fun remember(address: String, armored: String?) {
        knownState.update { it + (address to armored) }
    }

    private fun lockFor(address: String): Mutex = synchronized(locks) { locks.getOrPut(address) { Mutex() } }

    private suspend fun entry(address: String): PgpKeyEntity? = runSuspendCatching { cache.get(address) }.getOrNull()

    /** The cached key for [address] whatever its age, without the network. */
    suspend fun cached(address: String): String? {
        val wanted = addressKey(address)
        val entity = entry(wanted)
        entity?.let { remember(wanted, it.armored) }
        return entity?.armored
    }

    /** Cached keys whatever their age, without the network: lower-cased address → key, or null when none is cached. */
    suspend fun cachedKeys(addresses: Collection<String>): Map<String, String?> =
        addresses.map(::addressKey).distinct().associateWith { cached(it) }

    /** Look up [address]'s key: the cache while fresh, else the network; null when none was found. */
    suspend fun lookup(address: String): String? {
        val wanted = addressKey(address)
        if (wanted.isEmpty() || !wanted.contains('@')) return null
        return lookOnce(wanted).await().key
    }

    /**
     * [address]'s key as far as can be told within [timeoutMs]: a fresh cached answer at once,
     * else the lookup's; when the lookup can't tell (offline) or is slower, a cached entry of any
     * age, else [KeyAnswer.Unknown]. A slow lookup goes on and fills the cache.
     */
    suspend fun keyWithin(address: String, timeoutMs: Long = SEND_LOOKUP_MS): KeyAnswer {
        val wanted = addressKey(address)
        if (wanted.isEmpty() || !wanted.contains('@')) return KeyAnswer.Known(null)
        val looked = withTimeoutOrNull(timeoutMs) { lookOnce(wanted).await() }
        if (looked != null) return if (looked.known) KeyAnswer.Known(looked.key) else KeyAnswer.Unknown
        val entity = entry(wanted) ?: return KeyAnswer.Unknown
        return KeyAnswer.Known(entity.armored)
    }

    // One lookup at a time per address, in the directory's own scope so a caller giving up doesn't stop it.
    private fun lookOnce(wanted: String): Deferred<Looked> = synchronized(pending) {
        pending[wanted]?.takeIf { it.isActive } ?: scope.async {
            runSuspendCatching { look(wanted) }
                .onFailure { Log.w(TAG, "lookup failed", it) }
                .getOrDefault(Looked(null, known = false))
        }.also { pending[wanted] = it }
    }

    private suspend fun look(wanted: String): Looked = lockFor(wanted).withLock {
        val now = clock()
        val entity = entry(wanted)
        val fresh = entity != null && now - entity.fetchedAt < if (entity.armored != null) FOUND_KEEP_MS else MISS_KEEP_MS
        if (entity != null && fresh) {
            remember(wanted, entity.armored)
            Looked(entity.armored, known = true)
        } else {
            when (val answer = (fetcher ?: ::fetch)(wanted)) {
                is Answer.Found -> {
                    save(PgpKeyEntity(wanted, answer.key, answer.source.wire, now, entity?.seenAt ?: 0L))
                    Looked(answer.key, known = true)
                }
                Answer.None -> {
                    // An Autocrypt key stays until a lookup finds a newer one; a miss doesn't erase it.
                    val kept = entity?.armored?.takeIf { entity.source == KeySource.AUTOCRYPT.wire }
                    save(PgpKeyEntity(wanted, kept, entity?.source ?: KeySource.WKD.wire, now, entity?.seenAt ?: 0L))
                    Looked(kept, known = true)
                }
                // Offline or a server down: use what was cached, and don't remember a miss that can't be vouched for.
                Answer.Unreachable -> {
                    if (entity != null) remember(wanted, entity.armored)
                    Looked(entity?.armored, known = entity != null)
                }
            }
        }
    }

    /** Look up these addresses in the background, never blocking the caller (composing). */
    fun request(addresses: Collection<String>) {
        for (address in addresses.map(::addressKey).filter { it.contains('@') }.distinct()) lookOnce(address)
    }

    /** Keys for every address (cache or network), lower-cased address → key or null. */
    suspend fun keysFor(addresses: Collection<String>): Map<String, String?> =
        addresses.map(::addressKey).distinct().associateWith { lookup(it) }

    /**
     * The key an incoming message's Autocrypt header gave for its sender, kept when that message is
     * newer than the one that set the cached key.
     */
    suspend fun noteAutocrypt(address: String, armored: String, messageDate: Long) {
        val wanted = addressKey(address)
        lockFor(wanted).withLock {
            val entity = entry(wanted)
            if (entity != null && entity.seenAt >= messageDate) return@withLock
            save(PgpKeyEntity(wanted, armored, KeySource.AUTOCRYPT.wire, clock(), messageDate))
        }
    }

    private suspend fun save(entity: PgpKeyEntity) {
        remember(entity.address, entity.armored)
        runSuspendCatching { cache.put(entity) }.onFailure { Log.w(TAG, "key cache write failed", it) }
    }

    private suspend fun fetch(address: String): Answer {
        val urls = runCatching { wkdUrls(address) }.getOrNull() ?: return Answer.None
        for (url in listOf(urls.advanced, urls.direct)) {
            (get(url, address, KeySource.WKD) as? Answer.Found)?.let { return it }
        }
        // Most domains have no WKD host at all, so only keys.openpgp.org's answer tells offline from "none".
        return get(vksUrl(address), address, KeySource.VKS)
    }

    private suspend fun get(url: String, address: String, source: KeySource): Answer = withContext(Dispatchers.IO) {
        val connection = try {
            URI(url).toURL().openConnection() as HttpURLConnection
        } catch (_: Exception) {
            return@withContext Answer.None
        }
        try {
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.instanceFollowRedirects = true
            when (connection.responseCode) {
                HttpURLConnection.HTTP_OK -> {
                    val bytes = connection.inputStream.use { it.readNBytes(MAX_ANSWER_BYTES + 1) }
                    val key = if (bytes.size > MAX_ANSWER_BYTES) null else keyFromAnswer(bytes, address)
                    key?.let { Answer.Found(it, source) } ?: Answer.None
                }
                HttpURLConnection.HTTP_NOT_FOUND -> Answer.None
                else -> Answer.Unreachable
            }
        } catch (_: IOException) {
            Answer.Unreachable
        } finally {
            connection.disconnect()
        }
    }
}
