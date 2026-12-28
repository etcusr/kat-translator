package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class KatImeDictationTest {
    @Test fun continuePastOneMinuteAndStopAtTen() {
        assertFalse(KatImeDictation.expired(60_000))
        assertFalse(KatImeDictation.expired(599_999))
        assertTrue(KatImeDictation.expired(600_000))
        assertTrue(KatImeDictation.expired(600_220))
    }

    @Test fun timerRollsOverToMinutes() {
        assertEquals("0:00", KatImeDictation.elapsed(0))
        assertEquals("0:59", KatImeDictation.elapsed(59))
        assertEquals("1:00", KatImeDictation.elapsed(60))
        assertEquals("9:59", KatImeDictation.elapsed(599))
        assertEquals("10:00", KatImeDictation.elapsed(600))
    }
}
