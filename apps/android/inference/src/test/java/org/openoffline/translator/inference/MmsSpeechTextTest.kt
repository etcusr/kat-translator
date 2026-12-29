package org.openoffline.translator.inference
import org.junit.Assert.*
import org.junit.Test
class MmsSpeechTextTest {
    private val tokens="  0\nh 1\ne 2\nl 3\no 4\n"
    @Test fun canonicalCaseNormalization(){assertEquals("hello!",MmsSpeechText.prepare("Hello!",tokens,"la"))}
    @Test(expected=IllegalArgumentException::class)fun rejectForeignWords(){MmsSpeechText.prepare("Hello кот",tokens,"la")}
    @Test(expected=IllegalArgumentException::class)fun rejectUnverifiedNumberLanguage(){MmsSpeechText.prepare("12",tokens,"la")}
    @Test fun tamilNativeNumberPronunciation(){
        // ICU release-78.3 icu4c/source/data/rbnf/ta.txt, cardinal rule 12.
        val expected="பன்னிரண்டு"
        val tamil=expected.toSet().mapIndexed{index,letter->"$letter $index"}.joinToString("\n")
        assertEquals(expected,MmsSpeechText.prepare("12",tamil,"ta"))
    }
    @Test fun repeatedNumbersUseNativeWordsForEachValueAndStillCheckEveryMark(){
        val words="பன்னிரண்டு"
        val tamil=words.toSet().mapIndexed{index,letter->"$letter $index"}.joinToString("\n")
        val input=List(40){"12"}.joinToString(", ")
        assertEquals(List(40){words}.joinToString(", "),MmsSpeechText.prepare(input,tamil,"ta"))
        assertThrows(IllegalArgumentException::class.java){
            MmsSpeechText.prepare("$input\u0301",tamil,"ta")
        }
    }
    @Test fun utteranceValidatesEveryPartAndDoesNotTreatMultiCharacterTokensAsLetters() {
        val session = MmsSpeechText.Utterance(tokens + "аб 9\n𐐨 10", "la")
        assertEquals("hello", session.prepare("Hello"))
        assertEquals("𐐨", session.prepare("𐐨"))
        assertThrows(IllegalArgumentException::class.java) { session.prepare("аб") }
        assertThrows(IllegalArgumentException::class.java) { session.prepare("123") }
        assertEquals("hello!", session.prepare("HELLO!"))
    }
    @Test fun oversizedIdentifierIsNotSplitIntoPronounceableAmounts() {
        val error = assertThrows(IllegalArgumentException::class.java) {
            MmsSpeechText.prepare("1".repeat(100_000),tokens,"ta")
        }
        assertTrue(error.message.orEmpty().contains("spell them out"))
    }
    @Test fun missingNativeNumberRulesNeverUseEnglishFallback(){
        for(language in listOf("bn","kn","pa","mr"))assertThrows(IllegalArgumentException::class.java){
            MmsSpeechText.prepare("12",tokens,language)
        }
    }
}
