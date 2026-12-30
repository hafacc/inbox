package cc.hafa.inbox.core.compose

/** the alt text of an inline image from [filename]: its name without the extension or brackets. */
fun imageAlt(filename: String): String =
    filename.filterNot { it == '[' || it == ']' || it == '\\' }.replace(Regex("""\.[^.]+$"""), "")

/** The inline image reference for [filename], its name without the extension as the alt text. */
fun imageMarkdown(filename: String, contentId: String): String = "![${imageAlt(filename)}](cid:$contentId)"

private val IMAGE_REFERENCE = Regex("""!\[([^\]\n]*)]\(cid:([^$SPACE()]+)\)""", RegexOption.IGNORE_CASE)

/** a piece of a line of the body: words, or an inline image the editor shows as the image. */
sealed interface ImagePiece {
    /** words, as typed. */
    data class Words(
        /** the words */
        val text: String,
    ) : ImagePiece

    /** an inline image, `![alt](cid:contentId)` in the markdown. */
    data class Image(
        /** its alt text */
        val alt: String,
        /** its part's Content-ID */
        val contentId: String,
    ) : ImagePiece
}

/** [text] cut into words and the inline images (`![alt](cid:id)`) among them, in order. */
fun imagePieces(text: String): List<ImagePiece> {
    val pieces = mutableListOf<ImagePiece>()
    var at = 0
    for (match in IMAGE_REFERENCE.findAll(text)) {
        if (match.range.first > at) pieces += ImagePiece.Words(text.substring(at, match.range.first))
        val (alt, contentId) = match.destructured
        pieces += ImagePiece.Image(alt, contentId)
        at = match.range.last + 1
    }
    if (at < text.length) pieces += ImagePiece.Words(text.substring(at))
    return pieces
}
