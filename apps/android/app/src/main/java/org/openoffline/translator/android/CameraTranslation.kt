package org.openoffline.translator.android

/** A short-lived worker cache. Exact text matters for case, digits and punctuation. */
internal class CameraTranslation(private val capacity: Int = 0) {
    data class Route(val source: String, val target: String, val model: String?, val quality: Boolean)
    private var route: Route? = null
    private val cache = LinkedHashMap<String, VoxTranslationReview.Result>(16, .75f, true)

    fun translate(
        lines: List<String>, current: Route, guard: () -> Unit, infer: (String) -> String
    ): List<VoxTranslationReview.Result> {
        if (route != current) {
            cache.clear()
            route = current
        }
        // Keep every rectangle in reading order, even after eviction in a crowded frame.
        val seen = HashMap<String, VoxTranslationReview.Result>()
        return lines.map { line ->
            guard()
            seen.getOrPut(line) {
                cache[line] ?: run {
                    val checks = if (current.model == "vox")
                        VoxTranslationReview(line, current.source, current.target) else null
                    val request = if (checks?.travel == true)
                        VoxTravel.prepare(line, current.source, current.target, false) else line
                    val raw = infer(request)
                    guard()
                    val value = checks?.finish(request, raw) ?: VoxTranslationReview.Result(raw, false)
                    if (capacity > 0 && value.text.isNotBlank() && line.length + value.text.length <= 4096) {
                        cache[line] = value
                        if (cache.size > capacity) cache.remove(cache.keys.first())
                    }
                    value
                }
            }
        }
    }
}

/** Sampling is approximate. Periodic recognition still checks for a changed digit
 * between sample points. Never throttle a failed or superseded read. */
internal class CameraRefresh {
    private var last: CameraSample? = null
    private var completedAt = 0L

    fun completed(sample: CameraSample, now: Long) {
        last = sample
        completedAt = now
    }

    fun reset() { last = null }

    fun maySkip(sample: CameraSample, now: Long): Boolean {
        val prior = last ?: return false
        if (now - completedAt in 0 until 1400L && prior.similar(sample, 4)) return true
        reset()
        return false
    }
}

internal class CameraSample(
    private val width: Int, private val height: Int, private val revision: Long, private val luma: IntArray
) {
    private fun compatible(other: CameraSample) = revision == other.revision && width == other.width &&
        height == other.height && luma.size == other.luma.size
    fun similar(other: CameraSample, maxDelta: Int): Boolean = compatible(other) &&
        luma.indices.all { kotlin.math.abs(luma[it] - other.luma[it]) <= maxDelta }
    fun moved(other: CameraSample): Boolean {
        if (!compatible(other)) return true
        val limit = .025f * 255 * luma.size
        var distance = 0
        for (i in luma.indices) {
            distance += kotlin.math.abs(luma[i] - other.luma[i])
            if (distance > limit) return true
        }
        return false
    }
}
