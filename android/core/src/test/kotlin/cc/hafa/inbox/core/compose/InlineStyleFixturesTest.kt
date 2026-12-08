package cc.hafa.inbox.core.compose

import cc.hafa.inbox.core.testing.Fixtures
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Runs latr's `inline-style-fixtures.json` (copied into `shared/testdata/`), as latr's own test does. */
class InlineStyleFixturesTest {
    @Suppress("UNCHECKED_CAST")
    private val cases = Fixtures.load("inline-style-fixtures.json")["cases"] as List<Map<String, Any?>>

    @Test
    fun `parse and plain match the shared fixture`() {
        for (case in cases) {
            val name = case["name"] as String
            val input = case["in"] as String
            @Suppress("UNCHECKED_CAST")
            val expected = (case["spans"] as List<List<Any?>>).map { (style, start, end) ->
                listOf(style, (start as Number).toInt(), (end as Number).toInt())
            }
            val actual = InlineStyle.parse(input).map { listOf(it.style.name.lowercase(), it.start, it.end) }
            assertEquals("$name: spans", expected, actual)
            assertEquals("$name: plain", case["plain"], InlineStyle.plain(input))
        }
    }

    // The fastest of a few parses of [text], in milliseconds, so a busy machine's pauses drop out.
    private fun parseMs(text: String): Double = (1..3).minOf {
        val started = System.nanoTime()
        InlineStyle.parse(text)
        (System.nanoTime() - started) / 1_000_000.0
    }

    @Test
    fun `adversarial long text parses in linear time`() {
        val half = "*a ".repeat(10_000) + "b_ ".repeat(10_000)
        val whole = "*a ".repeat(20_000) + "b_ ".repeat(20_000)
        parseMs(whole)
        val halfMs = parseMs(half)
        val wholeMs = parseMs(whole)
        // Twice the text takes about twice as long when linear, four times when quadratic.
        assertTrue("took ${wholeMs}ms, ${halfMs}ms for half", wholeMs < 3 * halfMs + 50)
    }
}
