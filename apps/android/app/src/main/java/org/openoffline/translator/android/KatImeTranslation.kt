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

private val editorLines = Regex("""[^\r\n\u2028\u2029]+""")

internal fun translateImeVox(
    text: String, from: String, to: String, speech: Boolean, guard: () -> Unit,
    translate: (String, Boolean) -> String?,
): VoxTranslationReview.Result {
    val review = VoxTranslationReview(text, from, to)
    // Keep indentation and the editor's original line endings outside the glossary.
    val request = if (!review.travel) text else editorLines.replace(text) { match ->
        guard()
        val line = match.value
        val trimmed = line.trim()
        if (trimmed.isEmpty()) line else line.takeWhile { it.isWhitespace() } +
            VoxTravel.prepare(trimmed, from, to, speech) + line.takeLastWhile { it.isWhitespace() }
    }
    val raw = translateImeDraft(request, from, to, guard, translate)
    return review.finish(request, raw)
}
