package cc.hafa.inbox.pgp

import cc.hafa.inbox.data.PgpKeyEntity
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

private const val DAY_MS = 24L * 60 * 60 * 1000
private const val NOW = 100 * DAY_MS
private const val ANA = "ana@example.com"

class KeyDirectoryTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val stored = mutableMapOf<String, PgpKeyEntity>()
    private var fetches = 0

    private val cache = object : KeyCache {
        override suspend fun get(address: String) = synchronized(stored) { stored[address] }

        override suspend fun put(entity: PgpKeyEntity) {
            synchronized(stored) { stored[entity.address] = entity }
        }
    }

    private fun directory(answer: suspend () -> Answer) = KeyDirectory(cache, scope, { _ -> fetches++; answer() }, { NOW })

    private fun cached(key: String?, ageMs: Long) {
        stored[ANA] = PgpKeyEntity(ANA, key, "wkd", NOW - ageMs, 0L)
    }

    @After
    fun tearDown() = scope.cancel()

    @Test
    fun `a fresh cached answer counts at once`() = runBlocking<Unit> {
        cached("k1", DAY_MS)
        val keys = directory { error("no lookup") }
        assertEquals(KeyAnswer.Known("k1"), keys.keyWithin(ANA, timeoutMs = 50))
        assertEquals(0, fetches)
    }

    @Test
    fun `offline with nothing cached is unknown`() = runBlocking<Unit> {
        assertEquals(KeyAnswer.Unknown, directory { Answer.Unreachable }.keyWithin(ANA, timeoutMs = 1_000))
    }

    @Test
    fun `offline with a stale entry goes by it`() = runBlocking<Unit> {
        cached("k1", 30 * DAY_MS)
        assertEquals(KeyAnswer.Known("k1"), directory { Answer.Unreachable }.keyWithin(ANA, timeoutMs = 1_000))
    }

    @Test
    fun `a slow lookup is unknown after the limit and still fills the cache`() = runBlocking<Unit> {
        val gate = CompletableDeferred<Unit>()
        val keys = directory {
            gate.await()
            Answer.Found("k2", KeySource.WKD)
        }
        assertEquals(KeyAnswer.Unknown, keys.keyWithin(ANA, timeoutMs = 50))
        gate.complete(Unit)
        withTimeout(5_000) { while (cache.get(ANA) == null) delay(10) }
        assertEquals("k2", cache.get(ANA)?.armored)
    }

    @Test
    fun `a slow lookup falls back to a stale entry`() = runBlocking<Unit> {
        cached(null, 30 * DAY_MS)
        val gate = CompletableDeferred<Unit>()
        val keys = directory {
            gate.await()
            Answer.None
        }
        assertEquals(KeyAnswer.Known(null), keys.keyWithin(ANA, timeoutMs = 50))
        gate.complete(Unit)
    }

    @Test
    fun `a confirmed miss is no key`() = runBlocking<Unit> {
        assertEquals(KeyAnswer.Known(null), directory { Answer.None }.keyWithin(ANA, timeoutMs = 1_000))
        assertNull(cache.get(ANA)?.armored)
        assertEquals(1, fetches)
    }

    @Test
    fun `cached keys never look anything up`() = runBlocking<Unit> {
        cached("k1", 30 * DAY_MS)
        val keys = directory { error("no lookup") }
        assertEquals(mapOf(ANA to "k1", "ben@example.com" to null), keys.cachedKeys(listOf("Ana@Example.com", "ben@example.com")))
        assertEquals(0, fetches)
    }
}
