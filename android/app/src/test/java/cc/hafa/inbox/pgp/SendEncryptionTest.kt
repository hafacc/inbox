package cc.hafa.inbox.pgp

import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.pgp.PlainReason
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SendEncryptionTest {
    private val me = "me@hafa.cc"
    private val ana = Person("Ana Diaz", "ana@example.com")
    private val ben = Person("Ben Ito", "ben@example.com")
    private val cal = Person("", "cal@example.com")

    private fun state(
        recipients: List<Person>,
        keys: Map<String, String?>,
        hasKey: Boolean = true,
        unlocked: Boolean = true,
        from: String = me,
    ) = sendEncryption(from, recipients, keys, hasKey, unlocked)

    @Test
    fun `everyone with a key goes encrypted, with a lock`() {
        val encrypted = state(listOf(ana, ben), mapOf("ana@example.com" to "k1", "ben@example.com" to "k2"))
        assertEquals(SendEncryption.Encrypted, encrypted)
        assertEquals(EncryptionMark.LOCK, encryptionMark(encrypted, sendPlain = false))
        assertNull(plainReason(encrypted, sendPlain = false))
        assertNull(encryptionNote(encrypted, sendPlain = false))
    }

    @Test
    fun `a locked phone still shows a lock until the user chooses to send as is`() {
        val locked = state(listOf(ana), mapOf("ana@example.com" to "k1"), unlocked = false)
        assertEquals(SendEncryption.Locked, locked)
        assertEquals(EncryptionMark.LOCK, encryptionMark(locked, sendPlain = false))
        assertEquals("Encrypted once you unlock this phone; Send asks", encryptionNote(locked, sendPlain = false))
        assertEquals(EncryptionMark.WARNING, encryptionMark(locked, sendPlain = true))
        assertEquals(PlainReason.CHOSEN, plainReason(locked, sendPlain = true))
        assertEquals("Not encrypted — you chose to send without encryption", encryptionNote(locked, sendPlain = true))
        assertEquals("Not encrypted — you chose to send without encryption", warningText(locked, sendPlain = true))
        assertNull(warningText(locked, sendPlain = false))
        assertEquals(ChipMark.LOCK, chipMark(EncryptionMark.LOCK, "k1", lookedUp = true))
    }

    @Test
    fun `someone without a key warns only when another has one`() {
        val mixed = state(listOf(ana, ben), mapOf("ana@example.com" to "k1", "ben@example.com" to null))
        assertEquals(SendEncryption.Missing(listOf(ben), warn = true, quiet = false), mixed)
        assertEquals(EncryptionMark.WARNING, encryptionMark(mixed, sendPlain = false))
        assertEquals(PlainReason.MISSING_KEYS, plainReason(mixed, sendPlain = false))
        assertNull(encryptionNote(mixed, sendPlain = false))
        assertEquals("Not encrypted — Ben has no key", warningText(mixed, sendPlain = false))
        assertEquals(ChipMark.WARNING, chipMark(EncryptionMark.WARNING, "k1", lookedUp = true))
        assertEquals(ChipMark.NO_KEY, chipMark(EncryptionMark.WARNING, null, lookedUp = true))
        assertNull(chipMark(EncryptionMark.WARNING, null, lookedUp = false))

        val none = state(listOf(ben, cal), mapOf("ben@example.com" to null, "cal@example.com" to null))
        assertNull(encryptionMark(none, sendPlain = false))
        assertNull(plainReason(none, sendPlain = false))
        assertNull(warningText(none, sendPlain = false))
        assertNull(chipMark(null, null, lookedUp = true))
        val three = state(listOf(ana, ben, cal, Person("Dee", "dee@example.com")), mapOf("ana@example.com" to "k1", "ben@example.com" to null, "cal@example.com" to null, "dee@example.com" to null))
        assertEquals("Not encrypted — 3 people have no key", warningText(three, sendPlain = false))
        val two = state(listOf(ana, ben, cal), mapOf("ana@example.com" to "k1", "ben@example.com" to null, "cal@example.com" to null))
        assertEquals("Not encrypted — Ben and cal@example.com have no key", warningText(two, sendPlain = false))
    }

    @Test
    fun `without a key of its own the account is told to set one up`() {
        val keyed = state(listOf(ana), mapOf("ana@example.com" to "k1"), hasKey = false)
        assertEquals(SendEncryption.NoOwnKey, keyed)
        assertEquals(EncryptionMark.WARNING, encryptionMark(keyed, sendPlain = false))
        assertEquals(PlainReason.NO_OWN_KEY, plainReason(keyed, sendPlain = false))
        assertNull(encryptionNote(keyed, sendPlain = false))
        assertEquals("Not encrypted — encryption isn't set up", warningText(keyed, sendPlain = false))

        // someone lacks a key too: the warning names who.
        val mixed = state(listOf(ana, ben), mapOf("ana@example.com" to "k1", "ben@example.com" to null), hasKey = false)
        assertEquals(EncryptionMark.WARNING, encryptionMark(mixed, sendPlain = false))
        assertEquals(PlainReason.MISSING_KEYS, plainReason(mixed, sendPlain = false))
        assertEquals("Not encrypted — Ben has no key", warningText(mixed, sendPlain = false))
    }

    @Test
    fun `pending lookups, other senders and no recipients show nothing`() {
        assertEquals(SendEncryption.Pending, state(listOf(ana, ben), mapOf("ana@example.com" to "k1")))
        assertEquals(SendEncryption.Plain, state(listOf(ana), mapOf("ana@example.com" to "k1"), from = "me@example.com"))
        assertEquals(SendEncryption.Plain, state(emptyList(), emptyMap()))
        assertNull(encryptionMark(SendEncryption.Pending, sendPlain = false))
    }

    @Test
    fun `sent notes say why mail went unencrypted`() {
        assertEquals("Sent unencrypted — encryption wasn't set up", sentPlainText(PlainReason.NO_OWN_KEY))
        assertEquals("Sent unencrypted — not everyone had a key", sentPlainText(PlainReason.MISSING_KEYS))
        assertEquals("Sent unencrypted — you chose to", sentPlainText(PlainReason.CHOSEN))
    }
}
