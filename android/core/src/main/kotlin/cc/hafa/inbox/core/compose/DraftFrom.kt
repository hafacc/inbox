package cc.hafa.inbox.core.compose

import cc.hafa.inbox.core.address.ADDRESS_DOMAIN

// Gmail saves a draft from an address it can't send from (an @hafa.cc one not added to Gmail) as
// from the account's own address, so the address it was written from rides along in a header Gmail
// keeps. Ported from shared/src/compose/draft-from.ts; both run draft-from-fixtures.json.

/** The header naming the address a draft was written from. */
const val DRAFT_FROM_HEADER = "X-Inbox-From"

private val UNFOLDED_LINE = Regex("\r\n(?![ \t])")
private val FOLD = Regex("\r\n[ \t]")

// The address in a `From` value: inside its last `<…>`, else the value itself.
private fun fromAddressOf(value: String): String {
    val open = value.lastIndexOf('<')
    val close = value.lastIndexOf('>')
    return (if (open >= 0 && close > open) value.substring(open + 1, close) else value).trim()
}

// Whether an address is plain and on the @hafa.cc domain.
private fun isOwnDomain(address: String): Boolean =
    isPlainAddress(address) && address.lowercase().endsWith("@$ADDRESS_DOMAIN")

/**
 * A message (CRLF text) as it is saved to Gmail as a draft: with a `X-Inbox-From` header naming its
 * `From` address first when that is on @hafa.cc and the message has none, else unchanged.
 */
fun withDraftFrom(mime: String): String {
    val end = mime.indexOf("\r\n\r\n")
    val header = if (end < 0) mime else mime.substring(0, end)
    val lines = header.split(UNFOLDED_LINE)
    fun named(name: String) = lines.filter { it.lowercase().startsWith("${name.lowercase()}:") }
    val froms = named("From")
    if (froms.size != 1 || named(DRAFT_FROM_HEADER).isNotEmpty()) return mime
    val address = fromAddressOf(froms[0].substring("From:".length).replace(FOLD, " "))
    return if (isOwnDomain(address)) "$DRAFT_FROM_HEADER: $address\r\n$mime" else mime
}

/**
 * The address a draft read back from Gmail was written from: its `X-Inbox-From` ([marked]) when
 * that is one plain @hafa.cc address, else its `From` address ([from]).
 */
fun draftFrom(from: String, marked: String?): String {
    val address = marked?.trim().orEmpty()
    return if (isOwnDomain(address)) address else from
}
