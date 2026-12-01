package cc.hafa.inbox.core.send

// Port of shared/src/outbox-copies.ts: an encrypted send with Bcc recipients writes its first
// message's doc `{id}` and one doc per Bcc copy, `{id}-bcc-{n}`. Web, Android and InboxCore run
// shared/testdata/outbox-copy-fixtures.json.

import cc.hafa.inbox.core.compose.CRLF
import cc.hafa.inbox.core.compose.addressKey
import cc.hafa.inbox.core.compose.foldHeader
import cc.hafa.inbox.core.compose.formatAddressList
import cc.hafa.inbox.core.mail.Person

// A copy's id: the send's id, `-bcc-`, and its number.
private val COPY_ID = Regex("^(.+)-bcc-([1-9]\\d*)$")

/** The outbox doc id of a split send's copy number [copy] (from 1). */
fun copyOutboxId(baseId: String, copy: Int): String = "$baseId-bcc-$copy"

/** A Bcc copy's number, or null for a send's first doc. */
fun copyNumber(id: String): Int? = COPY_ID.matchEntire(id)?.groupValues?.get(2)?.toIntOrNull()

/** Whether an outbox doc id is a Bcc copy's. */
fun isCopyId(id: String): Boolean = COPY_ID.matches(id)

/** The id of the send a doc belongs to: its own, or the first message's for a copy. */
fun baseOutboxId(id: String): String = COPY_ID.matchEntire(id)?.groupValues?.get(1) ?: id

/** The ids among [ids] of one send, in order: the first message's and its copies'. */
fun sendGroup(ids: Iterable<String>, baseId: String): List<String> = ids.filter { baseOutboxId(it) == baseId }

/** [count] copy numbers not used by any doc of the send yet, ascending. */
fun nextCopyNumbers(ids: Iterable<String>, baseId: String, count: Int): List<Int> {
    val highest = sendGroup(ids, baseId).mapNotNull(::copyNumber).maxOrNull() ?: 0
    return (1..count).map { highest + it }
}

/** A Bcc copy of a split send: its outbox doc id and its draft's outer Bcc. */
data class CopyRecipients(
    /** the copy's outbox doc id, `{id}-bcc-{n}` */
    val id: String,
    /** its draft's outer `Bcc` */
    val bcc: List<Person>,
)

/**
 * The Bcc list a split send's draft gets back when the send is canceled: the draft's own Bcc
 * ([draftBcc]; an only-Bcc send's first message names its recipient), then each copy's recipients
 * in copy order, each address once.
 */
fun restoredBcc(draftBcc: List<Person>, copies: List<CopyRecipients>): List<Person> =
    (draftBcc + copies.sortedBy { copyNumber(it.id) ?: 0 }.flatMap { it.bcc }).distinctBy { addressKey(it.email) }

// Where a message's header block ends: its first empty line.
private val HEADER_END = Regex("\r?\n\r?\n")
private val LINE_END = Regex("\r?\n")
// A line ending that ends the message.
private val TRAILING_LINE_END = Regex("\r?\n$")
// Fields after which a new Bcc field goes.
private val ADDRESS_FIELDS = setOf("from", "to", "cc")

/**
 * [message] (MIME text) with its top-level `Bcc` field set to [bcc], or removed when [bcc] is
 * empty; the rest is kept as it is, so an encrypted draft gets its Bcc list back without being
 * decrypted. The new field takes the old one's place, else follows the last From, To or Cc, else
 * ends the header block, with the message's first line ending (CRLF when it has none).
 */
fun withBccHeader(message: String, bcc: List<Person>): String {
    val end = HEADER_END.find(message)?.range?.first ?: TRAILING_LINE_END.find(message)?.range?.first ?: message.length
    val head = message.substring(0, end)
    val rest = message.substring(end)
    val newline = LINE_END.find(message)?.value ?: CRLF
    val fields = mutableListOf<MutableList<String>>()
    if (head.isNotEmpty()) {
        for (line in head.split(LINE_END)) {
            val last = fields.lastOrNull()
            if ((line.startsWith(" ") || line.startsWith("\t")) && last != null) last += line else fields += mutableListOf(line)
        }
    }
    fun nameOf(field: List<String>): String = field.first().substringBefore(":").trim().lowercase()
    val old = fields.indexOfFirst { nameOf(it) == "bcc" }
    val after = fields.indexOfLast { nameOf(it) in ADDRESS_FIELDS }
    val at = if (old != -1) old else if (after == -1) fields.size else after + 1
    val lines = mutableListOf<String>()
    var placed = bcc.isEmpty()
    fun place() {
        if (placed) return
        lines += foldHeader("Bcc", formatAddressList(bcc)).split(CRLF)
        placed = true
    }
    fields.forEachIndexed { index, field ->
        if (nameOf(field) == "bcc") return@forEachIndexed
        if (index >= at) place()
        lines += field
    }
    place()
    return lines.joinToString(newline) + rest
}
