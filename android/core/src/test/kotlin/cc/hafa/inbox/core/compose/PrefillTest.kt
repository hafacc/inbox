package cc.hafa.inbox.core.compose

import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.InputStream

/** `mailto:` links and shares from other apps as a new message's start (`shared/testdata/prefill-fixtures.json`). */
class PrefillTest {
    private val fixtures = Fixtures.load("prefill-fixtures.json")

    @Suppress("UNCHECKED_CAST")
    private fun people(raw: Any?): List<Person> =
        (raw as List<Map<String, Any?>>).map { Person(it["name"] as String, it["email"] as String) }

    @Suppress("UNCHECKED_CAST")
    private fun strings(raw: Any?): List<String> = raw as List<String>

    private fun prefill(raw: Any?): ComposePrefill? = (raw as Map<*, *>?)?.let { fields ->
        ComposePrefill(
            to = people(fields["to"]),
            cc = people(fields["cc"]),
            bcc = people(fields["bcc"]),
            subject = fields["subject"] as String,
            body = fields["body"] as String,
        )
    }

    @Test
    fun mailto() {
        for (case in Fixtures.cases(fixtures, "mailto")) {
            assertEquals(case["name"] as String, prefill(case["expect"]), parseMailtoPrefill(case["uri"] as String))
        }
    }

    @Test
    fun merge() {
        for (case in Fixtures.cases(fixtures, "merge")) {
            val fields = case["share"] as Map<*, *>
            val share = ComposePrefill(
                to = prefillAddresses(strings(fields["to"])),
                cc = prefillAddresses(strings(fields["cc"])),
                bcc = prefillAddresses(strings(fields["bcc"])),
                subject = fields["subject"] as String,
                body = fields["body"] as String,
            )
            val link = (case["link"] as String?)?.let(::parseMailtoPrefill)
            assertEquals(case["name"] as String, prefill(case["expect"]), mergePrefill(link, share))
        }
    }

    @Test
    fun aSharedFileIsReadWholeWhenAMessageCanCarryIt() {
        val bytes = ByteArray(20_000) { it.toByte() }
        assertArrayEquals(bytes, readAttachment(ByteArrayInputStream(bytes)))
        assertArrayEquals(ByteArray(0), readAttachment(ByteArrayInputStream(ByteArray(0))))
    }

    @Test
    fun aSharedFileTooBigForAMessageStopsBeingRead() {
        var read = 0L
        val endless = object : InputStream() {
            override fun read(): Int {
                read++
                return 0
            }
        }
        assertNull(readAttachment(endless))
        assertTrue(encodedSize(read) > MAX_MESSAGE_BYTES)
        assertTrue(read < MAX_MESSAGE_BYTES)
        val limit = 3_000L
        val fits = generateSequence(1L) { it + 1 }.first { encodedSize(it + 1) > limit }
        assertEquals(fits, readAttachment(ByteArrayInputStream(ByteArray(fits.toInt())), limit)?.size?.toLong())
        assertNull(readAttachment(ByteArrayInputStream(ByteArray(fits.toInt() + 1)), limit))
    }
}
