package org.openoffline.translator.inference

import org.junit.Assert.*
import org.junit.Test

class PcmRecorderTest {
    @Test fun everySignedSampleSurvivesIrregularReadsAndSnapshotsAcrossBlocks() {
        val buffer = RecordingBuffer()
        val input = ShortArray(65536) { (it + Short.MIN_VALUE).toShort() }
        val expected = FloatArray(input.size) { input[it] / 32768f }
        val frame = ShortArray(512)
        var at = 0
        while (at < input.size) {
            val n = minOf(input.size - at, if (at % 2 == 0) 511 else 480)
            input.copyInto(frame, 0, at, at + n)
            buffer.append(frame, n)
            at += n
        }
        frame.fill(0)
        buffer.append(frame, 0)
        assertEquals(input.size, buffer.size)
        assertArrayEquals(expected, buffer.samples(0, buffer.size), 0f)
        for ((start, end) in listOf(0 to 0, 16383 to 16385, 410 to 49000, 65536 to 65536))
            assertArrayEquals(expected.copyOfRange(start, end), buffer.samples(start, end), 0f)
        assertThrows(IllegalArgumentException::class.java) { buffer.samples(-1, 0) }
        assertThrows(IllegalArgumentException::class.java) { buffer.samples(0, buffer.size + 1) }
        assertThrows(IllegalArgumentException::class.java) { buffer.append(frame, frame.size + 1) }
    }

    @Test fun keyboardDurationIsIndependentOfTheFullRecorder() {
        assertEquals(9_600_000, PcmRecorder(maxSeconds = 600).maxSamples)
        assertEquals(28_800_000, PcmRecorder().maxSamples)
        assertThrows(IllegalArgumentException::class.java) { PcmRecorder(maxSeconds = 0) }
        assertThrows(IllegalArgumentException::class.java) { PcmRecorder(maxSeconds = 1801) }
    }
}
