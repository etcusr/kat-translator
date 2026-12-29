package org.openoffline.translator.inference

import com.ibm.icu.text.RuleBasedNumberFormat
import com.ibm.icu.util.ULocale
import java.math.BigDecimal
import java.text.Normalizer
import java.util.Locale

/** Same no-silent-word-dropping contract as OfflineCore/MMSSpeechText.swift. */
object MmsSpeechText {
    private val numberLanguages=setOf("ta","kn","gu","km","my","ky","pa","lo","fo","bn","he","mr")
    private val numberPattern=Regex("[0-9]+(?:[.,][0-9]+)?")
    private val marks=setOf(Character.NON_SPACING_MARK.toInt(),Character.COMBINING_SPACING_MARK.toInt(),Character.ENCLOSING_MARK.toInt())
    fun prepare(text:String,tokens:String,language:String) = Utterance(tokens, language).prepare(text)

    /** One synthesis worker, one leased voice. Do not share mutable ICU state between jobs. */
    class Utterance(tokens: String, private val language: String) {
        private val supported = tokens.lineSequence().mapNotNull { line ->
            val end = line.lastIndexOf(' ')
            if (end > 0 && end == Character.charCount(line.codePointAt(0))) line.codePointAt(0) else null
        }.toSet()
        private val formatter by lazy(LazyThreadSafetyMode.NONE) {
            require(language in numberLanguages){"This voice cannot read these numbers; spell them out"}
            RuleBasedNumberFormat(ULocale(language),RuleBasedNumberFormat.SPELLOUT).also {
                require(it.getLocale(ULocale.VALID_LOCALE).language==language){"Native number pronunciation is unavailable"}
            }
        }

        fun prepare(text: String): String {
            var result=Normalizer.normalize(text,Normalizer.Form.NFC).lowercase(Locale.ROOT)
            result=numberPattern.replace(result){match->
                // Never parse or split an arbitrarily long identifier as a spoken amount.
                require(match.range.last - match.range.first < 340){"This voice cannot read these numbers; spell them out"}
                val nativeNumbers=formatter
                val value=BigDecimal(match.value.replace(',','.'))
                val words=try{nativeNumbers.format(value.longValueExact())}catch(_:ArithmeticException){
                    val approximate=value.toDouble()
                    require(approximate.isFinite()&&BigDecimal.valueOf(approximate).compareTo(value)==0){"Number cannot be pronounced exactly"}
                    nativeNumbers.format(approximate)
                }
                require(words.none{Character.isDigit(it)}){"Number pronunciation is unavailable"}
                words.lowercase(Locale.ROOT)
            }
            var offset=0
            while(offset<result.length){val scalar=result.codePointAt(offset);val type=Character.getType(scalar)
                if(Character.isDigit(scalar))require(scalar in supported){"This voice cannot read these numbers; spell them out"}
                if(Character.isLetter(scalar)||type in marks)
                    require(scalar in supported){"This voice does not support some letters; choose another voice"}
                offset+=Character.charCount(scalar)
            }
            return result
        }
    }
}
