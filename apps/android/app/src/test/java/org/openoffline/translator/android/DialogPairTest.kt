package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class DialogPairTest {
    @Test fun missingDeviceMeasurementsStaySeparate() {
        fun missing(memory:Double=1.0, gpu:Double=1.0, speech:Double=0.0) =
            deviceSamples(memory, gpu, speech).filterValues { it == null }.keys
        assertTrue(missing().isEmpty())
        assertEquals(setOf(DeviceStage.MEMORY), missing(memory=0.0))
        assertEquals(setOf(DeviceStage.TRANSLATION), missing(gpu=-1.0))
        assertEquals(setOf(DeviceStage.SPEECH), missing(speech=-1.0))
        assertEquals(DeviceStage.entries.toSet(), missing(Double.NaN, 0.0, Double.POSITIVE_INFINITY))
    }

    @Test fun importedAudioRetryRequiresCurrentCompletedPairAndExistingAudio() {
        val pair=DialogPair("en","ru")
        val request=requireNotNull(ImportedAudioRetry.completed(pair,"en","ru",3))
        assertEquals("ru",request.source);assertEquals("en",request.target)
        assertTrue(request.valid(pair,"en" to "ru",3,true,true))
        assertFalse(request.valid(pair,"ru" to "en",3,true,true))
        assertFalse(request.valid(DialogPair("en","fr"),"en" to "ru",3,true,true))
        assertFalse(request.valid(pair,"en" to "ru",4,true,true))
        assertFalse(request.valid(pair,"en" to "ru",3,false,true))
        assertFalse(request.valid(pair,"en" to "ru",3,true,false))
        assertNull(ImportedAudioRetry.completed(pair,"en","fr",3))
    }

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
    @Test fun onlyAnUnambiguousScriptCanReplaceMissingClassification() {
        for ((language, message) in listOf("zh" to "你好", "ja" to "こんにちは",
            "th" to "สวัสดี", "he" to "שלום", "ar" to "مرحبا")) {
            for (p in listOf(DialogPair("ru", language), DialogPair(language, "ru"))) {
                assertEquals(language, p.detect("$message WWW.EXAMPLE.COM") { null })
                assertEquals("ru", p.detect("Добрый день") { null })
                assertNull(p.detect(message) { "de" })
            }
        }
        val asian = DialogPair("ja", "zh")
        assertNull(asian.detect("明日") { null })
        assertEquals("ja", asian.detect("明日の天気") { null })
        assertNull(DialogPair("ru","zh").detect("да 对的") { "ru" })
        assertNull(DialogPair("ru","uk").detect("так") { null })
        assertNull(DialogPair("ru","vi").detect("Hello") { null })
        assertNull(DialogPair("ru","en").detect("français") { null })
        assertNull(DialogPair("ru","en").detect("да oui") { "ru" })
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
