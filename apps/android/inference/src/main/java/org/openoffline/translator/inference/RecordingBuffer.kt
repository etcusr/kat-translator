package org.openoffline.translator.inference

/** PCM16 stays in fixed blocks until a client requests a range. Callers hold the
 * recorder sample lock for writes and snapshots, or own a detached buffer. */
internal class RecordingBuffer {
    private val blocks = ArrayList<ShortArray>()
    var size = 0
        private set

    fun append(input: ShortArray, length: Int) {
        require(length in 0..input.size)
        var source = 0
        while (source < length) {
            val offset = size % BLOCK
            if (offset == 0) blocks.add(ShortArray(BLOCK))
            val n = minOf(length - source, BLOCK - offset)
            input.copyInto(blocks.last(), offset, source, source + n)
            size += n
            source += n
        }
    }

    fun samples(start: Int, end: Int): FloatArray {
        require(start in 0..end && end <= size) { "Invalid recorded sample range" }
        val result = FloatArray(end - start)
        var at = start
        while (at < end) {
            val block = blocks[at / BLOCK]
            val offset = at % BLOCK
            val n = minOf(end - at, BLOCK - offset)
            for (i in 0 until n) result[at - start + i] = block[offset + i] / 32768f
            at += n
        }
        return result
    }

    private companion object { const val BLOCK = 16384 }
}
