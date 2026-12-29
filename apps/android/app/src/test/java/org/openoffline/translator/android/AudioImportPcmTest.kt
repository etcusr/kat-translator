package org.openoffline.translator.android

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class AudioImportPcmTest {
    @get:Rule val folder = TemporaryFolder()

    private fun shorts(input: ShortArray): ByteArray =
        ByteBuffer.allocate(input.size * 2).order(ByteOrder.nativeOrder()).also {
            it.asShortBuffer().put(input)
        }.array()

    private fun convert(
        bytes: ByteArray, rate: Int, channels: Int = 1, floating: Boolean = false,
        packetSize: Int = bytes.size,
    ) = AudioImportPcm.decode(folder.root, { false }) { pcm ->
        for (start in bytes.indices step packetSize) {
            val data = ByteBuffer.wrap(bytes, start, minOf(packetSize, bytes.size - start))
            pcm.packet(data, rate, channels, floating)
        }
    }

    @Test fun fractionalSampleClocksProduceExactlyOneSecondIndependentOfPacketSize() {
        for (rate in listOf(11025, 22050, 44100, 48000)) {
            val source = ShortArray(rate) { ((it % 257 - 128) * 120).toShort() }
            val bytes = shorts(source)
            val result = convert(bytes, rate, packetSize = 511)
            assertEquals("rate $rate", 16000, result.size)
            assertArrayEquals(convert(bytes, rate), result, 0f)
            for (i in result.indices) {
                val position = i.toDouble() * rate / 16000
                val left = position.toInt()
                val right = minOf(left + 1, source.lastIndex)
                val expected = source[left] + (source[right] - source[left]) * (position - left)
                assertTrue(abs(result[i] * 32768 - expected) <= .500001)
            }
        }
    }

    @Test fun nativeSignedSamplesRoundTripAcrossSpoolAndPacketBoundaries() {
        val source = ShortArray(65536) { (it + Short.MIN_VALUE).toShort() }
        val result = convert(shorts(source), 16000, packetSize = 513)
        assertArrayEquals(FloatArray(source.size) { source[it] / 32768f }, result, 0f)
    }

    @Test fun partialFloatStereoFramesAreJoinedBeforeMixingAndClipping() {
        val bytes = ByteBuffer.allocate(32).order(ByteOrder.nativeOrder()).apply {
            putFloat(.75f); putFloat(-.25f)
            putFloat(1f); putFloat(-1f)
            putFloat(1.5f); putFloat(1.5f)
            putFloat(-1f); putFloat(-1f)
        }.array()
        val expected = floatArrayOf(.25f, 0f, 32767 / 32768f, -1f)
        for (size in listOf(1, 3, 7, 8, 13, 32)) {
            assertArrayEquals(expected, convert(bytes, 16000, 2, true, size), 0f)
        }
    }

    @Test fun holdsLastSampleForShortInputsAndRejectsAnIncompleteFinalFrame() {
        assertArrayEquals(floatArrayOf(.5f, .5f), convert(shorts(shortArrayOf(16384)), 8000, packetSize = 1), 0f)
        assertThrows(IllegalStateException::class.java) { convert(ByteArray(7), 16000, channels = 2) }
        assertThrows(IllegalStateException::class.java) {
            AudioImportPcm.decode(folder.root, { false }) {
                it.packet(ByteBuffer.wrap(ByteArray(3)), 16000, 2, false)
                it.packet(ByteBuffer.wrap(ByteArray(5)), 16000, 1, true)
            }
        }
        assertTrue(folder.root.listFiles()!!.isEmpty())
    }

    @Test fun rejectsBrokenAudioAndRateChangesAndRemovesSpool() {
        val invalid = ByteBuffer.allocate(4).order(ByteOrder.nativeOrder()).putFloat(Float.NaN).array()
        assertThrows(IllegalStateException::class.java) { convert(invalid, 16000, floating = true) }
        assertThrows(IllegalArgumentException::class.java) { convert(ByteArray(2), 0) }
        assertThrows(IllegalStateException::class.java) {
            AudioImportPcm.decode(folder.root, { false }) {
                it.packet(ByteBuffer.wrap(ByteArray(2)), 16000, 1, false)
                it.packet(ByteBuffer.wrap(ByteArray(2)), 44100, 1, false)
            }
        }
        assertTrue(folder.root.listFiles()!!.isEmpty())
    }

    @Test fun cancellationAfterAFullBlockDoesNotPublishOrLeaveAudio() {
        var stopped = false
        val failure = assertThrows(IllegalStateException::class.java) {
            AudioImportPcm.decode(folder.root, { stopped }) {
                it.packet(ByteBuffer.wrap(ByteArray(32768)), 16000, 1, false)
                stopped = true
            }
        }
        assertEquals("Cancelled", failure.message)
        assertTrue(folder.root.listFiles()!!.isEmpty())
    }
}
