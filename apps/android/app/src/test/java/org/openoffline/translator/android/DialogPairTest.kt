package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class DialogPairTest {
    @Test fun ambiguousTextDoesNotSilentlyChooseTheFirstLanguage() {
        val pair=DialogPair("ru","en")
        assertEquals("ru",pair.detect("До вокзала") { null })
        assertEquals("en",pair.detect("Train station") { null })
        assertEquals("ru",pair.other("en"))
        assertNull(pair.other("vi"))
        assertNull(pair.detect("2026") { "ru" })
        assertNull(pair.detect("yes нет") { "ru" })
        assertNull(pair.detect("Xin chào") { "vi" })
        assertNull(pair.detect("https://example.com") { "en" })
        assertNull(DialogPair("en","vi").detect("Hotel") { null })
    }
    @Test fun priorContentApprovalDoesNotCoverNewMicrophoneTranscripts() {
        val fresh=PlanConsent(false,false)
        assertTrue(fresh.requires(PlanMode.AUTOMATIC))
        val legacy=fresh.approve(PlanMode.AUTOMATIC)
        assertFalse(legacy.requires(PlanMode.AUTOMATIC))
        assertTrue(legacy.requires(PlanMode.ONLINE))
        val granted=legacy.approve(PlanMode.ONLINE).approve(PlanMode.OFFLINE)
        for(mode in PlanMode.entries)assertFalse(granted.requires(mode))
    }
    @Test fun speechQualityDependsOnTheDeviceAndManualPreference() {
        for ((bytes,estimate,saving,expected) in listOf(
                Params(4,950f,false,"tinyasr"),Params(6,629f,false,"tinyasr"),
                Params(6,630f,false,"whisper"),Params(8,0f,false,"tinyasr"),
                Params(16,95f,false,"tinyasr"),Params(16,1200f,false,"whisper"),
                Params(16,Float.NaN,false,"tinyasr"),Params(16,1200f,true,"tinyasr"))) {
            val profile=SpeechPolicy(bytes*1_000_000_000L,estimate,saving)
            assertEquals(expected,profile.select("automatic"))
            for(choice in listOf("whisper","tinyasr","classic","system","parakeet-v2-en-int8"))
                assertEquals(choice,profile.select(choice))
        }
    }
    private data class Params(val bytes:Int,val estimate:Float,val saving:Boolean,val expected:String)
}
