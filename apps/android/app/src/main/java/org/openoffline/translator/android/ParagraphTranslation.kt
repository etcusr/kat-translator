package org.openoffline.translator.android

/** Preserve hard line/paragraph breaks independently of the model's whitespace handling. */
internal class ParagraphTranslation private constructor(val parts: List<String>, private val separators: List<String>) {
    fun join(translations: List<String>): String {
        require(translations.size <= parts.size)
        return buildString {
            translations.forEachIndexed { index, text ->
                if(index > 0) append(separators[index - 1])
                append(text.trim())
            }
        }
    }

    /** Repeated standalone lines share an inference only within this fallback, after the
     * contextual pass. Preserve order and check cancellation even for cached lines. */
    fun anchors(guard: () -> Unit, translate: (String) -> String): List<String> {
        val translated = mutableMapOf<String,String>()
        return parts.map { part ->
            guard()
            translated.getOrPut(part) { translate(part) }
        }
    }

    /** Unique invariant numbers/identifiers flag misplaced content, not translated spellings. */
    private fun markersMatch(groups: List<String>): Boolean {
        fun positions(texts: List<String>): Map<String,List<Int>> {
            val result = mutableMapOf<String,MutableList<Int>>()
            texts.forEachIndexed { index, text ->
                markerPattern.findAll(text).forEach { match -> result.getOrPut(match.value) { mutableListOf() }.add(index) }
            }
            return result
        }
        val source = positions(parts)
        val target = positions(groups)
        return source.all { (marker, location) ->
            val other = target[marker]
            location.size != 1 || other?.size != 1 || location.first() == other.first()
        }
    }

    /** Detect a compensating merge/split despite equal total sentence counts. */
    private fun boundariesPlausible(counts: List<Int>, targets: List<String>): Boolean {
        val sourceTotal = parts.sumOf(String::length)
        val offsets = targets.runningFold(0) { total, target -> total + target.length }
        val targetTotal = offsets.last()
        if(sourceTotal == 0 || targetTotal == 0) return false
        var sourcePrefix = 0
        var boundary = 0
        for(index in 0 until parts.lastIndex) {
            sourcePrefix += parts[index].length
            boundary += counts[index]
            val expected = sourcePrefix.toDouble() / sourceTotal
            fun error(i: Int) = kotlin.math.abs(offsets[i].toDouble() / targetTotal - expected)
            val margin = maxOf(0.005, 0.15 * minOf(parts[index].length, parts[index+1].length) / sourceTotal)
            val current = error(boundary)
            if(counts[index] > 1 && current - error(boundary-1) > margin) return false
            if(counts[index+1] > 1 && current - error(boundary+1) > margin) return false
        }
        return true
    }

    /** A simple list has no other digits that could be mistaken for a boundary. */
    private fun listItem(text: String, index: Int, punctuation: Char): Boolean {
        val prefix = (index + 1).toString() + punctuation
        if(!text.startsWith(prefix) || text.getOrNull(prefix.length)?.isWhitespace() != true) return false
        val body = text.substring(prefix.length)
        return body.any(Char::isLetter) && body.none(Char::isDigit) && !newline.containsMatchIn(body)
    }

    /** Restore list breaks only when the entire sequence survives, in order. */
    private fun numberedListGroups(whole: String): List<String>? {
        val target = whole.trim()
        val punctuation = target.getOrNull(1)?.takeIf { it == ')' || it == '.' } ?: return null
        val starts = listNumber.findAll(target).take(parts.size + 1).map { it.range.first }.toList()
        if(starts.size != parts.size || starts.first() != 0) return null
        val groups = starts.mapIndexed { i, start ->
            if(start > 0 && !target[start-1].isWhitespace()) return null
            val item = target.substring(start, starts.getOrNull(i+1) ?: target.length).trimEnd()
            if(!listItem(item, i, punctuation)) return null
            item
        }
        return checkedGroups(groups, target.length)
    }

    /** Recover repeated numbered headings without translating the parts again.
     * Require unique labels and numbers in order, and a preceding sentence ending. */
    private fun numberedHeadingGroups(whole: String): List<String>? {
        if(parts.size !in 3..64) return null
        val heading = Regex("""^([\p{L}\p{M}][\p{L}\p{M} \t]{0,40})[ \t]+([0-9]{2,12})[ \t]*[.。:：)](?![0-9])""")
        data class Head(val label: String, val id: String, val end: Int)
        fun prefix(value: String): Head? = heading.find(value)?.let { Head(it.groupValues[1].trim(),it.groupValues[2],it.range.last+1) }
        val source = parts.map { prefix(it) ?: return null }
        if(source.any { it.label != source.first().label } ||
            parts.zip(source).any { (part, head) -> part.substring(head.end).isBlank() }) return null
        val ids = source.map { it.id }
        if(ids.toSet().size != ids.size) return null
        val original = parts.joinToString("\n")
        val target = whole.trim()
        val translated = prefix(target) ?: return null
        if(translated.id != ids.first()) return null
        val label = Regex.escape(translated.label)
        val starts = mutableListOf<Int>()
        val ends = mutableListOf<Int>()
        for(id in ids) {
            val number = Regex.escape(id)
            val token = Regex("""(?<!\p{N})""" + number + """(?!\p{N})""")
            if(token.findAll(original).count()!=1 || token.findAll(target).count()!=1) return null
            val pattern = Regex("""(?<![\p{L}\p{M}\p{N}])""" + label + """[ \t]+""" + number + """[ \t]*[.。:：)](?![0-9])""")
            val match = pattern.find(target) ?: return null
            val start = match.range.first
            if(ends.isEmpty()) {
                if(start != 0) return null
            } else {
                val before = target.substring(0,start).lastOrNull { !it.isWhitespace() }
                if(start <= ends.last() || before == null || before !in ".!?。！？") return null
            }
            starts += start; ends += match.range.last+1
        }
        val groups = starts.indices.map { i ->
            val end = starts.getOrNull(i+1) ?: target.length
            if(ends[i]>=end || target.substring(ends[i],end).isBlank()) return null
            target.substring(starts[i],end)
        }
        return checkedGroups(groups, target.length)
    }

    private fun checkedGroups(groups: List<String>, targetTotal: Int): List<String>? {
        val sourceTotal = parts.sumOf(String::length)
        if(parts.zip(groups).any { (a,b) ->
            (b.trim().length.toDouble()/targetTotal)/(a.length.toDouble()/sourceTotal) !in 0.25..4.0
        } || !markersMatch(groups)) return null
        return groups
    }

    /** Preserve the whole contextual translation as-is except for hard breaks. */
    fun contextual(whole: String, from: String, to: String): String? {
        // Check these anchors even when the line count matches: a repeated
        // number and a missing number can otherwise cancel each other out.
        if(parts.size in 3..64 && parts.first().startsWith('1')) {
            val punctuation = parts.first().getOrNull(1)
            if((punctuation == ')' || punctuation == '.') &&
                parts.indices.all { listItem(parts[it], it, punctuation) }) {
                return numberedListGroups(whole)?.let(::join)
            }
        }
        of(whole)?.takeIf { it.parts.size == parts.size }?.let { return if(markersMatch(it.parts)) join(it.parts) else numberedHeadingGroups(whole)?.let(::join) }
        numberedHeadingGroups(whole)?.let { return join(it) }
        val counts = parts.map { maxOf(1, sentences(it, from).size) }
        val targets = sentences(whole, to)
        if(targets.size != counts.sum() || !boundariesPlausible(counts,targets)) return null
        var offset = 0
        val groups = counts.map { count ->
            targets.subList(offset, offset + count).joinToString("").also { offset += count }
        }
        return checkedGroups(groups, whole.length)?.let(::join)
    }

    /** Partition intact whole-document output using paragraph-only anchor translations. */
    fun align(whole: String, anchors: List<String>, from: String, to: String): String? {
        if(anchors.size != parts.size || parts.size > 64) return null
        val target = sentences(whole, to)
        if(target.size !in parts.size..128) return null
        fun grams(value: String): Set<String> {
            val chars = value.lowercase(java.util.Locale.ROOT).filter(Char::isLetterOrDigit)
            if(chars.length < 3) return if(chars.isEmpty()) emptySet() else setOf(chars)
            return buildSet { for(i in 0..chars.length-3) add(chars.substring(i,i+3)) }
        }
        // Different anchors can consider exactly the same target span. Bound
        // reuse by total text length, independent of the number of candidates.
        data class Span(val text: String, val grams: Set<String>)
        val spans = mutableMapOf<Int, Span>()
        var remaining = 32 * 1024
        data class Candidate(val score: Double, val texts: List<String>)
        var states = mapOf(0 to Candidate(0.0, emptyList()))
        anchors.map(::grams).forEachIndexed { index, anchor ->
            val count = maxOf(1, sentences(parts[index], from).size)
            val next = mutableMapOf<Int, Candidate>()
            for((begin, prior) in states) {
                val maximum = minOf(target.size - (parts.size - index - 1), begin + maxOf(6, count + 3))
                var group = ""
                for(end in (begin + 1)..maximum) {
                    val key = begin * (target.size + 1) + end
                    val cached = spans[key]
                    group = cached?.text ?: (group + target[end - 1])
                    val other = cached?.grams ?: grams(group)
                    if(cached == null && group.length <= remaining) {
                        spans[key] = Span(group, other)
                        remaining -= group.length
                    }
                    val denominator = anchor.size + other.size
                    if(denominator == 0) continue
                    val common = if(anchor.size <= other.size) anchor.count { it in other } else other.count { it in anchor }
                    val similarity = 2.0 * common / denominator
                    if(similarity < 0.35) continue
                    val score = prior.score + similarity
                    if(score > (next[end]?.score ?: -1.0)) next[end] = Candidate(score, prior.texts + group)
                }
            }
            states = next
            if(states.isEmpty()) return null
        }
        return states[target.size]?.takeIf { markersMatch(it.texts) }?.let { join(it.texts) }
    }

    private fun sentences(text: String, language: String): List<String> {
        val iterator = java.text.BreakIterator.getSentenceInstance(java.util.Locale.forLanguageTag(language))
        iterator.setText(text.replace('؟', '?').replace('।','!'))
        val result = mutableListOf<String>()
        var start = iterator.first()
        var end = iterator.next()
        while(end != java.text.BreakIterator.DONE) {
            val part = text.substring(start, end)
            if(part.isNotBlank()) result += part
            else if(result.isNotEmpty()) result[result.lastIndex] += part
            start = end
            end = iterator.next()
        }
        return result
    }

    fun restore(translations: List<String>): String {
        if(translations.size == parts.size) return join(translations)
        if(translations.size == 1) {
            val formatted = of(translations.single())
            if(formatted != null && formatted.parts.size == parts.size) return join(formatted.parts)
        }
        throw PlanException(PlanIssue.INVALID)
    }

    companion object {
        private val listNumber = Regex("""\p{Nd}+""")
        private val markerPattern = Regex("""(?<![\p{L}\p{N}])[A-Z]{1,6}[0-9]*(?![\p{L}\p{N}])|(?<![0-9])[0-9]+(?:[.,][0-9]+)?(?![0-9])""")
        private val newline = Regex("\\r\\n|[\\n\\r\\u000B\\u000C\\u0085\\u2028\\u2029]")
        fun of(text: String): ParagraphTranslation? {
            val parts = mutableListOf<String>()
            val separators = mutableListOf<String>()
            var breaks = 0
            newline.split(text).forEach { line ->
                val part = line.trim()
                if(part.isEmpty()) {
                    if(parts.isNotEmpty()) breaks++
                } else {
                    if(parts.isNotEmpty()) separators += "\n".repeat(breaks + 1)
                    parts += part
                    breaks = 0
                }
            }
            return if(parts.size > 1) ParagraphTranslation(parts, separators) else null
        }
    }
}
