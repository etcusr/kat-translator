package org.openoffline.translator.inference

import org.junit.Assert.*
import org.junit.Test

class PcmRecorderTest {
    @Test fun keyboardDurationIsIndependentOfTheFullRecorder() {
        assertEquals(9_600_000, PcmRecorder(maxSeconds = 600).maxSamples)
        assertEquals(28_800_000, PcmRecorder().maxSamples)
        assertThrows(IllegalArgumentException::class.java) { PcmRecorder(maxSeconds = 0) }
        assertThrows(IllegalArgumentException::class.java) { PcmRecorder(maxSeconds = 1801) }
    }
}
