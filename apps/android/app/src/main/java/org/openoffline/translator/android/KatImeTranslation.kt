package org.openoffline.translator.android

/** Reuse the app's paragraph alignment, but return the exact separators owned by
 * the editor (including CRLF, indentation and whitespace along the selection). */
internal fun translateImeDraft(
    text: String, from: String, to: String, guard: () -> Unit,
    translate: (String, Boolean) -> String?,
): String {
    val body = text.trim()
    require(body.isNotEmpty())

    fun request(part: String, whole: Boolean): String? {
        guard()
        val answer = translate(part, whole)
        guard()
        return answer?.trim()?.also { check(it.isNotEmpty()) }
    }

    // A null reply means the runtime hit its length limit. Never use a partial result.
    fun retry(part: String): String {
        val (left, right) = TextSegments.bisect(part)
        return listOf(left.trim(), right.trim()).filter { it.isNotEmpty() }.joinToString(" ") {
            request(it, false) ?: retry(it)
        }
    }

    val whole = request(body, true)
    val paragraphs = ParagraphTranslation.of(body)
    if (paragraphs == null) {
        return text.takeWhile { it.isWhitespace() } + (whole ?: retry(body)) + text.takeLastWhile { it.isWhitespace() }
    }

    fun lines(value: String?) = value?.let { ParagraphTranslation.of(it)?.parts }
        ?.takeIf { it.size == paragraphs.parts.size }
    val result = lines(whole?.let { paragraphs.contextual(it, from, to) }) ?: run {
        val anchors = paragraphs.anchors(guard) { part -> request(part, false) ?: retry(part) }
        guard()
        lines(whole?.let { paragraphs.align(it, anchors, from, to) }) ?: anchors
    }
    guard()
    return buildString {
        var cursor = 0
        paragraphs.parts.forEachIndexed { index, part ->
            val start = text.indexOf(part, cursor)
            check(start >= cursor)
            append(text, cursor, start)
            append(result[index])
            cursor = start + part.length
        }
        append(text, cursor, text.length)
    }
}
