package cc.hafa.inbox.core.compose

import cc.hafa.inbox.core.mail.CLOCK_FORMAT
import cc.hafa.inbox.core.mail.Person
import cc.hafa.inbox.core.mail.parseAddress
import cc.hafa.inbox.core.mail.strictPercentDecoded
import cc.hafa.inbox.core.snooze.SnoozeSuggestions.LABEL_LOCALE
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.serialization.Serializable

// Reply quoting and finding quotes to fold; a port of shared/src/compose/quote.ts.

/** The message a reply quotes. */
@Serializable
data class QuotedMessage(
    /** its sender (the first `From` mailbox) */
    val from: Person,
    /** when it was sent, epoch milliseconds (its `Date`, or Gmail's `internalDate`) */
    val date: Long,
    /** its plain-text body */
    val text: String,
    /** its HTML body, or null to quote [text] in the HTML part too */
    val html: String?,
)

/** A body split into what the sender wrote and the quoted message trailing it. */
data class QuoteSplit(
    /** everything before the quote; the whole input when there is none */
    val body: String,
    /** the trailing quote, attribution line included, or null when none was found */
    val quote: String?,
)

/** Inline style Gmail puts on its quote blockquote. */
const val QUOTE_BLOCKQUOTE_STYLE = "margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex"

private val ATTRIBUTION_DAY: DateTimeFormatter = DateTimeFormatter.ofPattern("EEE, MMM d, yyyy", LABEL_LOCALE)

internal fun escapeHtml(text: String): String =
    text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

/**
 * The line above a quote, in [zone] and 24-hour time:
 * `On Mon, Nov 2, 2026 at 11:50, Maya Chen <maya.chen@gmail.example.com> wrote:`; without a name the
 * address alone in angle brackets.
 */
fun quoteAttribution(from: Person, date: Long, zone: ZoneId = ZoneId.systemDefault()): String {
    val time = Instant.ofEpochMilli(date).atZone(zone)
    val name = from.name.trim()
    val who = if (name.isEmpty()) "<${from.email}>" else "$name <${from.email}>"
    return "On ${ATTRIBUTION_DAY.format(time)} at ${CLOCK_FORMAT.format(time)}, $who wrote:"
}

private val ATTRIBUTION_RE = Regex("""^On (\w{3}, \w{3} \d{1,2}, \d{4}) at (\d{2}:\d{2}), (.+) wrote:$""")

/**
 * The sender and time an attribution line written by [quoteAttribution] names, or null when the
 * line isn't in that form.
 */
fun parseQuoteAttribution(line: String, zone: ZoneId = ZoneId.systemDefault()): Pair<Person, Long>? {
    val match = ATTRIBUTION_RE.matchEntire(line.trim()) ?: return null
    val (day, time, who) = match.destructured
    return runCatching {
        val date = LocalDate.parse(day, ATTRIBUTION_DAY).atTime(LocalTime.parse(time, CLOCK_FORMAT)).atZone(zone)
        parseAddress(who) to date.toInstant().toEpochMilli()
    }.getOrNull()
}

private fun textLines(text: String): List<String> {
    val trimmed = markdownToText(text)
    return if (trimmed.isEmpty()) emptyList() else trimmed.split("\n")
}

/**
 * The quote for the plain-text part: the attribution, a blank line, then each line of the
 * original's text as `> line`, a blank line as `>`.
 */
fun quoteText(quote: QuotedMessage, zone: ZoneId = ZoneId.systemDefault()): String {
    val lines = textLines(quote.text).map { if (it.isEmpty()) ">" else "> $it" }
    val attribution = quoteAttribution(quote.from, quote.date, zone)
    return if (lines.isEmpty()) attribution else "$attribution\n\n${lines.joinToString("\n")}"
}

// what [quotableHtml] removes: from each opening match to the next closing match after it.
private val UNQUOTED_SPANS = listOf(
    Regex("""<!doctype""", RegexOption.IGNORE_CASE) to Regex(">"),
    Regex("""<!--""") to Regex("-->"),
    Regex("""<head\b""", RegexOption.IGNORE_CASE) to Regex("""</head\s*>""", RegexOption.IGNORE_CASE),
    Regex("""<script\b""", RegexOption.IGNORE_CASE) to Regex("""</script\s*>""", RegexOption.IGNORE_CASE),
    Regex("""</?(?:html|body)\b""", RegexOption.IGNORE_CASE) to Regex(">"),
)
private val BODY_START = Regex("""<body\b""", RegexOption.IGNORE_CASE)
private val BODY_END = Regex("""</body\s*>""", RegexOption.IGNORE_CASE)

// `html` without each span from a match of `opening` to the next match of `closing` after it, as
// replacing `opening[\s\S]*?closing` would give, in linear time: once one span has no end, no later
// one has either.
private fun removeSpans(html: String, opening: Regex, closing: Regex): String {
    val kept = StringBuilder()
    var from = 0
    var start = opening.find(html)
    while (start != null) {
        val end = closing.find(html, start.range.last + 1) ?: break
        kept.append(html, from, start.range.first)
        from = end.range.last + 1
        start = opening.find(html, from)
    }
    return kept.append(html, from, html.length).toString()
}

/**
 * The original's HTML as it goes inside the quote: the inside of `<body>` when there is one, with
 * the doctype, `<head>`, comments, scripts and `<html>`/`<body>` tags removed. Linear in the length
 * of [html].
 */
fun quotableHtml(html: String): String {
    val bodyTagEnd = BODY_START.find(html)?.let { html.indexOf('>', it.range.first) } ?: -1
    val inner = if (bodyTagEnd < 0) {
        html
    } else {
        html.substring(bodyTagEnd + 1, BODY_END.find(html, bodyTagEnd + 1)?.range?.first ?: html.length)
    }
    return UNQUOTED_SPANS.fold(inner) { text, (opening, closing) -> removeSpans(text, opening, closing) }.trim()
}

private val CID_URL_RE = Regex("""\bcid:([^"'\s)>;]+)""", RegexOption.IGNORE_CASE)

/**
 * The Content-IDs the quoted original's HTML shows as `cid:` URLs, in order of first use, each
 * once, looking only at [quotableHtml]; percent-decoded where that works. Empty for null. A reply
 * attaches those inline parts of the original again, so the quote's images aren't broken.
 */
fun quotedContentIds(html: String?): List<String> {
    if (html == null) return emptyList()
    val ids = mutableListOf<String>()
    for (match in CID_URL_RE.findAll(quotableHtml(html))) {
        val raw = match.groupValues[1]
        val id = strictPercentDecoded(raw) ?: raw
        if (id.isNotEmpty() && id !in ids) ids += id
    }
    return ids
}

private fun textAsHtml(text: String): String = "<div dir=\"auto\">${textLines(text).joinToString("<br>", transform = ::escapeHtml)}</div>"

/** The quote for the HTML part, in Gmail's `gmail_quote` markup so mail clients fold it away. */
fun quoteHtml(quote: QuotedMessage, zone: ZoneId = ZoneId.systemDefault()): String {
    val inner = quote.html?.let(::quotableHtml) ?: textAsHtml(quote.text)
    return "<div class=\"gmail_quote gmail_quote_container\">" +
        "<div dir=\"ltr\" class=\"gmail_attr\">${escapeHtml(quoteAttribution(quote.from, quote.date, zone))}<br></div>" +
        "<blockquote class=\"gmail_quote\" style=\"$QUOTE_BLOCKQUOTE_STYLE\">$inner</blockquote>" +
        "</div>"
}

private val ORIGINAL_MESSAGE = Regex("""^-{2,}\s*Original Message\s*-{2,}$""", RegexOption.IGNORE_CASE)
private val STARTS_WITH_ON = Regex("""^On\s""")

/**
 * Find the quote trailing a plain-text body: the last run of `>` lines (blank lines allowed
 * inside, only blank lines after) under an attribution line ending in `:`, or everything from
 * Outlook's `-----Original Message-----` line. No quote when the body above would be blank.
 */
fun splitQuotedText(text: String): QuoteSplit {
    val lines = normalizeNewlines(text).split("\n")
    fun isBlank(index: Int) = lines.getOrElse(index) { "" }.isBlank()
    fun split(index: Int): QuoteSplit {
        val body = lines.subList(0, index).joinToString("\n").trimEnd()
        return if (body.isBlank()) {
            QuoteSplit(text, null)
        } else {
            QuoteSplit(body, lines.subList(index, lines.size).joinToString("\n").trimEnd())
        }
    }

    val outlook = lines.indexOfFirst { ORIGINAL_MESSAGE.matches(it.trim()) }
    if (outlook >= 0) return split(outlook)

    var end = lines.size - 1
    while (end >= 0 && isBlank(end)) end--
    var start = end + 1
    for (index in end downTo 0) {
        val line = lines[index]
        if (line.startsWith(">")) {
            start = index
        } else if (line.isNotBlank()) {
            break
        }
    }
    if (start > end) return QuoteSplit(text, null)

    var attribution = start - 1
    while (attribution >= 0 && isBlank(attribution)) attribution--
    val line = lines.getOrElse(attribution) { "" }.trim()
    if (attribution < 0 || !line.endsWith(":")) return QuoteSplit(text, null)
    val above = lines.getOrElse(attribution - 1) { "" }.trim()
    if (!STARTS_WITH_ON.containsMatchIn(line) && STARTS_WITH_ON.containsMatchIn(above)) attribution--
    return split(attribution)
}

// quote markers, each tried at an opening div or blockquote tag.
private val QUOTE_MARKERS = listOf(
    """<(div|blockquote)\b[^>]*\bclass\s*=\s*["'][^"']*\bgmail_quote(?:_container)?\b[^>]*>""",
    """<(blockquote)\b[^>]*\btype\s*=\s*["']?cite\b[^>]*>""",
    """<(div)\b[^>]*\bclass\s*=\s*["'][^"']*\b(?:moz-cite-prefix|yahoo_quoted)\b[^>]*>""",
    """<(div)\b[^>]*\bid\s*=\s*["']?(?:divRplyFwdMsg|appendonsend)\b[^>]*>""",
).map { Regex(it, RegexOption.IGNORE_CASE) }
private val OUTLOOK_MARKER = Regex("divRplyFwdMsg|appendonsend", RegexOption.IGNORE_CASE)
private val ELEMENT_TAG = Regex("""<(/?)(div|blockquote)\b""", RegexOption.IGNORE_CASE)
private val RAW_TEXT_TAG = Regex("""<(style|script)\b""", RegexOption.IGNORE_CASE)
private val RAW_TEXT_ENDS = mapOf(
    "style" to Regex("""</style\s*>""", RegexOption.IGNORE_CASE),
    "script" to Regex("""</script\s*>""", RegexOption.IGNORE_CASE),
)
private val SPACE_ENTITY = Regex("&nbsp;|&#160;", RegexOption.IGNORE_CASE)

private class QuoteMarker(
    // index of the opening tag
    val start: Int,
    // whether the quote runs to the end of the body whatever follows (Outlook)
    val toEnd: Boolean,
    // index just past the tag closing the element, or the end of the body
    var end: Int,
)

// a body's quote markers in order, and the count of visible characters before each index.
private class HtmlOutline(val markers: List<QuoteMarker>, val visibleBefore: IntArray)

// read a body's quote markers and visible text in one linear pass. A tag runs from `<` to the next
// `>`; `<style>` and `<script>` elements, tags, `&nbsp;` and whitespace are invisible. An element
// ends at its matching close tag, counting nested tags of the same name.
@Suppress("CyclomaticComplexMethod", "LongMethod", "NestedBlockDepth")
private fun outlineHtml(html: String): HtmlOutline {
    val markers = mutableListOf<QuoteMarker>()
    val visibleBefore = IntArray(html.length + 1)
    // per element name, the open elements: a marker's index in `markers`, or -1.
    val open = mapOf("div" to ArrayDeque<Int>(), "blockquote" to ArrayDeque<Int>())
    // once a raw-text element has no end, none later has one either.
    val unclosed = mutableSetOf<String>()
    var visible = 0
    var index = 0
    // past the last `>`, no `<` starts a tag.
    val lastTagEnd = html.lastIndexOf('>')
    fun skip(to: Int) {
        visibleBefore.fill(visible, index + 1, to + 1)
        index = to
    }
    while (index < html.length) {
        val char = html[index]
        if (char == '<' && index < lastTagEnd) {
            val tagEnd = html.indexOf('>', index) + 1
            val rawName = RAW_TEXT_TAG.matchAt(html, index)?.groupValues?.get(1)?.lowercase()
            val rawEnd = if (rawName == null || rawName in unclosed) {
                null
            } else {
                RAW_TEXT_ENDS.getValue(rawName).find(html, index + rawName.length + 1).also { if (it == null) unclosed += rawName }
            }
            if (rawEnd != null) {
                skip(rawEnd.range.last + 1)
                continue
            }
            val element = ELEMENT_TAG.matchAt(html, index)
            if (element != null) {
                val stack = open.getValue(element.groupValues[2].lowercase())
                if (element.groupValues[1] == "/") {
                    val closed = stack.removeLastOrNull()
                    if (closed != null && closed >= 0) markers[closed].end = tagEnd
                } else {
                    val marker = QUOTE_MARKERS.firstNotNullOfOrNull { it.matchAt(html, index) }
                    if (marker == null) {
                        stack.addLast(-1)
                    } else {
                        stack.addLast(markers.size)
                        markers += QuoteMarker(index, OUTLOOK_MARKER.containsMatchIn(marker.value), html.length)
                    }
                }
            }
            skip(tagEnd)
            continue
        }
        if (char == '&' && SPACE_ENTITY.matchAt(html, index) != null) {
            skip(index + "&nbsp;".length)
            continue
        }
        if (!char.isWhitespace()) visible++
        index++
        visibleBefore[index] = visible
    }
    return HtmlOutline(markers, visibleBefore)
}

/**
 * Find the quote trailing an HTML body by the markup mail clients put around one (Gmail, Apple
 * Mail, Outlook, Thunderbird, Yahoo): the first marker after whose element every bit of visible
 * text lies inside later markers. Plain string slicing, so either half may hold unbalanced tags;
 * sanitize each before showing it. Either way the body ends at its last visible content
 * ([trimTrailingBlankHtml]), so the line break mail puts before a quote doesn't show as a blank line.
 * Takes time about linear in the body's length, whatever it holds.
 */
fun splitQuotedHtml(html: String): QuoteSplit {
    val (markers, visibleBefore) = outlineHtml(html).let { it.markers to it.visibleBefore }
    fun hasVisible(from: Int, to: Int) = visibleBefore[to] > visibleBefore[from]
    // the first marker starting at or after `position`.
    fun markerFrom(position: Int): Int {
        val found = markers.binarySearch { it.start.compareTo(position) }
        return if (found >= 0) found else -found - 1
    }
    // whether only quotes follow a marker's element. The walk from one marker reaches the next
    // marker after it and then goes on exactly as that marker's own walk does, so answers are shared.
    val quotesOnly = arrayOfNulls<Boolean>(markers.size)
    fun onlyQuotesAfter(index: Int): Boolean {
        val chain = mutableListOf<Int>()
        var current = index
        var answer: Boolean? = quotesOnly[current]
        while (answer == null) {
            chain += current
            val cursor = markers[current].end
            val next = markerFrom(cursor)
            val nextMarker = markers.getOrNull(next)
            answer = when {
                nextMarker == null -> !hasVisible(cursor, html.length)
                hasVisible(cursor, nextMarker.start) -> false
                nextMarker.toEnd -> true
                else -> quotesOnly[next]
            }
            current = next
        }
        for (visited in chain) quotesOnly[visited] = answer
        return answer
    }
    for ((index, marker) in markers.withIndex()) {
        if (!marker.toEnd && !onlyQuotesAfter(index)) continue
        return if (hasVisible(0, marker.start)) {
            QuoteSplit(trimTrailingBlankHtml(html.substring(0, marker.start)), html.substring(marker.start))
        } else {
            QuoteSplit(trimTrailingBlankHtml(html), null)
        }
    }
    return QuoteSplit(trimTrailingBlankHtml(html), null)
}

// Elements that are blank when they hold nothing visible, unless sized or colored by attributes.
private val BLANK_ELEMENTS = setOf("div", "p", "span", "font", "b", "i", "u", "strong", "em")

// tags read at an index; each counts only when it ends where the tag being read does.
private val OPENING_TAG = Regex(
    """<([a-z]+)\b(?:[^>]*?\s(style|height|bgcolor|background)\s*=)?[^>]*>""",
    RegexOption.IGNORE_CASE,
)
private val CLOSING_TAG = Regex("""</([a-z]+)\s*>""", RegexOption.IGNORE_CASE)
private val LINE_BREAK = Regex("""<br\b[^>]*>""", RegexOption.IGNORE_CASE)
private val SPACE_ENTITIES = listOf("&nbsp;", "&#160;", "&#xa0;")

// `pattern` matched in `html` exactly from `start` to `end`, or null.
private fun tagAt(pattern: Regex, html: String, start: Int, end: Int): MatchResult? =
    pattern.matchAt(html, start)?.takeIf { it.range.last + 1 == end }

// whether `html` from `start` to `end` opens a blank element named `name` (any such name when null).
private fun opensBlank(html: String, start: Int, end: Int, name: String? = null): Boolean {
    val match = tagAt(OPENING_TAG, html, start, end) ?: return false
    val tagName = match.groupValues[1].lowercase()
    return tagName in BLANK_ELEMENTS && (name == null || tagName == name) && match.groups[2] == null
}

// a closed blank element the cut has entered: its name and where the cut stood before it.
private class BlankFrame(val name: String, val cut: Int)

// where `html` up to `end` stops once trailing blanks are cut. Walks back without recursion: inside a
// closed blank element only line breaks, blanks and closed blank elements are cut, not opening tags.
@Suppress("CyclomaticComplexMethod", "LoopWithTooManyJumpStatements")
private fun blankStart(html: String, end: Int): Int {
    val frames = ArrayDeque<BlankFrame>()
    var cut = end
    while (true) {
        while (true) {
            while (cut > 0 && html[cut - 1].isWhitespace()) cut--
            val entity = SPACE_ENTITIES.firstOrNull { cut >= it.length && html.regionMatches(cut - it.length, it, 0, it.length, ignoreCase = true) }
            if (entity == null) break
            cut -= entity.length
        }
        var reached = cut
        val tagStart = if (cut > 0 && html[cut - 1] == '>') html.lastIndexOf('<', cut - 1) else -1
        if (tagStart >= 0) {
            if (tagAt(LINE_BREAK, html, tagStart, cut) != null || (frames.isEmpty() && opensBlank(html, tagStart, cut))) {
                cut = tagStart
                continue
            }
            val closing = tagAt(CLOSING_TAG, html, tagStart, cut)?.groupValues?.get(1)?.lowercase()
            if (closing != null && closing in BLANK_ELEMENTS) {
                frames.addLast(BlankFrame(closing, cut))
                cut = tagStart
                continue
            }
        }
        // the innermost element entered is cut whole when its opening tag ends at the blanks before
        // its closing tag; otherwise everything is kept from where the cut stood before it.
        while (true) {
            val frame = frames.removeLastOrNull() ?: return reached
            val openStart = if (reached > 0 && html[reached - 1] == '>') html.lastIndexOf('<', reached - 1) else -1
            if (openStart >= 0 && opensBlank(html, openStart, reached, frame.name)) {
                cut = openStart
                break
            }
            reached = frame.cut
        }
    }
}

/**
 * HTML without the blank lines at its end: trailing whitespace, `&nbsp;`, `<br>`s, and `div`, `p`,
 * `span`, `font`, `b`, `i`, `u`, `strong` and `em` elements holding only those, left open or closed.
 * An element with a `style`, `height`, `bgcolor` or `background` attribute counts as drawn and stays.
 */
fun trimTrailingBlankHtml(html: String): String = html.substring(0, blankStart(html, html.length))

/**
 * A quote kept only as text (a reopened reply whose original isn't at hand): the attribution's
 * sender and time, and the quoted lines without their `> `. Null when the attribution can't be read.
 */
fun quoteFromText(quote: String, zone: ZoneId = ZoneId.systemDefault()): QuotedMessage? {
    val lines = normalizeNewlines(quote).split("\n")
    val attributionEnd = lines.indexOfFirst { it.trim().endsWith(":") }
    if (attributionEnd < 0) return null
    val attribution = lines.subList(0, attributionEnd + 1).joinToString(" ") { it.trim() }
    val (from, date) = parseQuoteAttribution(attribution, zone) ?: return null
    val text = lines.drop(attributionEnd + 1).joinToString("\n") { line ->
        when {
            line.startsWith("> ") -> line.substring(2)
            line.startsWith(">") -> line.substring(1)
            else -> line
        }
    }.trim('\n')
    return QuotedMessage(from, date, text, null)
}
