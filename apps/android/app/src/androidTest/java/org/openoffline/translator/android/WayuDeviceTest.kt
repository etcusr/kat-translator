package org.openoffline.translator.android

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.inference.WayuAssets

/** Real embedded CPython / shared Thai frontend; no voice weights or microphone needed. */
@RunWith(AndroidJUnit4::class)
class WayuDeviceTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    @Test fun sharedAppleThaiTokensMatchExactly() {
        assertArrayEquals(longArrayOf(0,53,162,76,158,58,7,53,162,63,56,171,53,162,60,43,58,172,0),WayuAssets.tokens(context,"ขอบคุณครับ"))
    }
    @Test fun embeddedEnglishPronunciationIsPreserved() {
        assertArrayEquals(longArrayOf(0,60,51,158,43,53,173,16,92,123,156,72,44,0),WayuAssets.tokens(context,"เรียก Grab"))
    }
    @Test fun numericNormalizationMatchesSpokenThai() {
        assertArrayEquals(WayuAssets.tokens(context,"ราคา สองร้อยห้าสิบ บาท"),WayuAssets.tokens(context,"ราคา 250 บาท"))
    }
    @Test fun romanizedNamesAreSpokenAsWordsAndCodesStaySeparate() {
        val phrase = WayuAssets.tokens(context,"โรงแรม Suski เวลา 18:35 น.")
        assertTrue(phrase.size < WayuAssets.tokens(context,"โรงแรม SUSKI เวลา 18:35 น.").size)
        assertArrayEquals(WayuAssets.tokens(context,"เอส ยู เอส เค ไอ"),WayuAssets.tokens(context,"SUSKI"))
        assertTrue(WayuAssets.tokens(context,"ห้อง B12").size > WayuAssets.tokens(context,"ห้อง B").size)
    }
    @Test fun ambiguousLatinNameIsSpelledInThai() {
        assertArrayEquals(WayuAssets.tokens(context,"ไป แซด โอ คิว เอส เค วาย เวลา 18:35 น."),
                          WayuAssets.tokens(context,"ไป Zoqsky เวลา 18:35 น."))
    }
    @Test fun unsupportedLettersFailWithoutDroppingWords() {
        val error=assertThrows(IllegalStateException::class.java){WayuAssets.tokens(context,"สวัสดี Ж")}
        assertTrue("Initialization failures must not masquerade as valid word rejection",error.message.orEmpty().contains("without dropping words"))
    }
}
