package org.openoffline.translator.android

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.round

/** Streaming conversion from interleaved decoder packets to 16 kHz mono PCM16.
 * The sample clock is exact even when the input rate is not a multiple of 16 kHz. */
internal class AudioImportPcm private constructor(
    private val spool: RandomAccessFile,
    private val cancelled: () -> Boolean,
) {
    private val block = ByteArray(32 * 1024)
    private var used = 0
    private var count = 0
    private var rate = 0
    private var sourceFrames = 0L
    private var previous = 0.0
    private val partial = ByteBuffer.allocate(32 * 4).order(ByteOrder.nativeOrder())
    private var held = 0
    private var heldChannels = 0
    private var heldFloat = false

    fun packet(input: ByteBuffer, sampleRate: Int, channels: Int, floatingPoint: Boolean) {
        require(sampleRate > 0 && channels in 1..32) { "Unsupported decoded audio format" }
        check(rate == 0 || rate == sampleRate) { "Audio sample rate changes mid-stream" }
        rate = sampleRate
        val frameSize = channels * if (floatingPoint) 4 else 2
        val data = input.duplicate().order(ByteOrder.nativeOrder())
        if (held != 0) {
            check(heldChannels == channels && heldFloat == floatingPoint) { "Incomplete decoded audio frame" }
            val n = minOf(frameSize - held, data.remaining())
            data.get(partial.array(), held, n)
            held += n
            if (held < frameSize) return
            partial.rewind()
            frame(partial, channels, floatingPoint)
            held = 0
        }
        while (data.remaining() >= frameSize) frame(data, channels, floatingPoint)
        if (data.hasRemaining()) {
            held = data.remaining()
            heldChannels = channels
            heldFloat = floatingPoint
            data.get(partial.array(), 0, held)
        }
    }

    private fun frame(data: ByteBuffer, channels: Int, floatingPoint: Boolean) {
        if (sourceFrames % 16384L == 0L) check(!cancelled()) { "Cancelled" }
        // Work in signed PCM16 units. All native 16 kHz samples, including -32768,
        // pass through unchanged. Accumulate in double before rounding a mixed frame.
        var mono = 0.0
        repeat(channels) { mono += if (floatingPoint) data.float * 32768.0 else data.short.toDouble() }
        mono /= channels
        check(mono.isFinite()) { "Invalid decoded audio sample" }
        val now = sourceFrames * TARGET
        while (count.toLong() * rate <= now) {
            val distance = now - count.toLong() * rate
            write(if (distance == 0L) mono else mono + (previous - mono) * (distance.toDouble() / TARGET))
        }
        previous = mono
        sourceFrames++
    }

    private fun write(sample: Double) {
        check(count < TARGET * 60 * 30) { "Audio exceeds the 30-minute limit" }
        val pcm = round(sample).toInt().coerceIn(-32768, 32767)
        block[used++] = pcm.toByte()
        block[used++] = (pcm shr 8).toByte()
        count++
        if (used == block.size) {
            check(!cancelled()) { "Cancelled" }
            spool.write(block)
            used = 0
        }
    }

    private fun finish(): FloatArray {
        check(held == 0) { "Incomplete decoded audio frame" }
        // Hold the final sample up to, but never including, the exact source duration.
        while (count.toLong() * rate < sourceFrames * TARGET) write(previous)
        check(count > 0) { "No audio samples" }
        check(!cancelled()) { "Cancelled" }
        if (used > 0) spool.write(block, 0, used)
        spool.seek(0)
        val result = FloatArray(count)
        var offset = 0
        while (offset < count) {
            check(!cancelled()) { "Cancelled" }
            val length = minOf(block.size / 2, count - offset)
            spool.readFully(block, 0, length * 2)
            for (i in 0 until length) {
                val pcm = (block[2 * i].toInt() and 255) or (block[2 * i + 1].toInt() shl 8)
                result[offset + i] = pcm / 32768f
            }
            offset += length
        }
        return result
    }

    companion object {
        private const val TARGET = 16000

        fun decode(directory: File, cancelled: () -> Boolean, consume: (AudioImportPcm) -> Unit): FloatArray {
            check(!cancelled()) { "Cancelled" }
            val file = File.createTempFile("audio-import-", ".pcm", directory)
            var linked = true
            try {
                return RandomAccessFile(file, "rw").use { spool ->
                    // Android keeps the open descriptor valid. Even process death
                    // cannot leave an imported recording in the cache by name.
                    linked = !file.delete()
                    val pcm = AudioImportPcm(spool, cancelled)
                    consume(pcm)
                    pcm.finish()
                }
            } finally {
                if (linked) file.delete()
            }
        }
    }
}
