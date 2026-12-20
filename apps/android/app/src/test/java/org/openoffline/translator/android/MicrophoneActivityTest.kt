package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class MicrophoneActivityTest {
    @Test fun normalizedLevelsMatchAppleDecibelsAndIgnoreInvalidSamples() {
        for (invalid in listOf(0f, -1f, .001f, Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY)) {
            assertEquals(0f, MicrophoneActivity.normalized(invalid), 0f)
        }
        assertEquals(.5f, MicrophoneActivity.normalized(.01584893f), .00001f)
        assertEquals(1f, MicrophoneActivity.normalized(.251189f), .00001f)
        assertEquals(1f, MicrophoneActivity.normalized(2f), 0f)
    }

    @Test fun recordsRealLevelsAndForgetsStaleOrSilentInput() {
        val quiet = MicrophoneActivity.quiet
        val noise = quiet.sample(.2f, false, 0)
        assertFalse(noise.speechDetected)
        val speech = noise.sample(.005f, true, 349)
        assertTrue(speech.speechDetected)
        assertEquals(25, speech.levels.size)
        assertEquals(noise.levels.last(), speech.levels[23])
        assertTrue(speech.levels.last() > 0f && speech.levels.last() < speech.levels[23])
        assertTrue(quiet.levels.all { it == 0f })
        assertSame(quiet, speech.sample(.2f, true, 350))
        assertSame(quiet, speech.sample(0f, false, 0))
        var history = noise
        repeat(25) { history = history.sample(.005f, false, 31) }
        assertTrue(history.levels.all { it == speech.levels.last() })
    }
}
