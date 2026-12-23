package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import java.io.File

class EnglishPronunciationTest {
    private val dictionary by lazy {
        val relative = "shared/packages/OfflineCore/Sources/OfflineCore/Resources/EnglishPronunciation.tsv"
        val file = generateSequence(File(requireNotNull(System.getProperty("user.dir"))).absoluteFile) { it.parentFile }
            .map { File(it, relative) }.first { it.isFile }
        EnglishPronunciation(file.readBytes())
    }
    @Test fun identicalToAppleDictionary() {
        val result = dictionary.reading("Checking the voiceover of the translation.")
        assertEquals("tʃɛkɪŋ ðə vɔɪsoʊvɚ ʌv ðə tɹænzleɪʃən.",result.ipa)
        assertEquals("че́кинг зэ во́йсоувэр ав зэ трэнзлэ́йшэн.",result.cyrillic)
        assertFalse(result.unknown)
        assertEquals("ðoʊ θɹu ɹʌf kɑf",dictionary.reading("though through rough cough").ipa)
    }
    @Test fun unknownAndNumbersRemainOriginal() {
        val result = dictionary.reading("Don’t stop; Café Qzxvnotaword 18:35!")
        assertTrue(result.unknown)
        assertEquals("doʊnt stɑp; Café Qzxvnotaword 18:35!",result.ipa)
        assertEquals("доунт стап; Café Qzxvnotaword 18:35!",result.cyrillic)
        assertNull(dictionary.reading("Qzxvnotaword").cyrillic)
        assertNull(dictionary.reading("18:35").cyrillic)
    }
}
