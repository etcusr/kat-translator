package org.openoffline.translator.android

import java.util.Locale

/** Display-only CMUdict reading. Keep the byte array and line offsets, rather
 * than loading 125,000 strings into a map. No network or spelling guesses. */
internal class EnglishPronunciation(private val bytes: ByteArray) {
    private val offsets: IntArray
    init {
        require(bytes.isNotEmpty() && bytes.last() == 10.toByte())
        val starts = IntArray(bytes.count { it == 10.toByte() })
        var index = 1
        for (i in 0 until bytes.lastIndex) if (bytes[i] == 10.toByte()) starts[index++] = i + 1
        offsets = starts
    }
    private fun lookup(word: String): List<String>? {
        if (word.isEmpty() || word.any { it !in 'a'..'z' && it != '\'' }) return null
        val key = word.toByteArray(Charsets.US_ASCII)
        var lo = 0
        var hi = offsets.size
        while (lo < hi) {
            val mid = lo + (hi - lo) / 2
            val start = offsets[mid]
            val end = if (mid + 1 < offsets.size) offsets[mid + 1] - 1 else bytes.lastIndex
            var tab = start
            while (tab < end && bytes[tab] != 9.toByte()) tab++
            if (tab == end) return null
            val length = tab - start
            var i = 0
            while (i < minOf(length, key.size) && bytes[start+i] == key[i]) i++
            val comparison = if(i == minOf(length,key.size)) length.compareTo(key.size)
                else (bytes[start+i].toInt() and 255).compareTo(key[i].toInt() and 255)
            when {
                comparison == 0 -> return String(bytes, tab+1, end-tab-1, Charsets.UTF_8).split(' ')
                comparison < 0 -> lo = mid + 1
                else -> hi = mid
            }
        }
        return null
    }

    private fun sounds(sequence: List<String>): Pair<String,String>? {
        val vowels = sequence.count { it.lastOrNull()?.isDigit() == true }
        val ipa = StringBuilder()
        val ru = StringBuilder()
        var preceding = ""
        for (phone in sequence) {
            val stress = phone.lastOrNull()?.digitToIntOrNull()
            val key = if(stress == null) phone else phone.dropLast(1)
            val (phonetic,approx) = when {
                key == "AH" && stress == 0 -> "ə" to "э"
                key == "ER" && stress == 0 -> "ɚ" to "эр"
                key == "EH" && preceding in setOf("CH","JH","Y") -> "ɛ" to "е"
                else -> phones[key] ?: return null
            }
            ipa.append(phonetic)
            val vowel = approx.indexOfFirst { it in "аеёиоуыэюя" }
            if (stress == 1 && vowels > 1 && vowel >= 0)
                ru.append(approx.substring(0,vowel+1)).append('\u0301').append(approx.substring(vowel+1))
            else ru.append(approx)
            preceding = key
        }
        return ipa.toString() to ru.toString()
    }

    data class Reading(val ipa:String, val cyrillic:String?, val unknown:Boolean)
    fun reading(text:String):Reading {
        val ipa=StringBuilder()
        val ru=StringBuilder()
        var known=false
        var unknown=false
        // Only reuse sound pairs inside this page. Never retain a user's words in the dictionary.
        val soundsByWord=mutableMapOf<String,Pair<String,String>>()
        var cursor=0
        for (match in words.findAll(text)) {
            val start=match.range.first
            ipa.append(text,cursor,start);ru.append(text,cursor,start)
            val word=match.value.lowercase(Locale.ROOT).replace('’','\'').replace('‘','\'').replace('ʼ','\'')
            val value=soundsByWord[word] ?: lookup(word)?.let(::sounds)?.also { soundsByWord[word]=it }
            if(value != null) { ipa.append(value.first);ru.append(value.second);known=true }
            else { ipa.append(match.value);ru.append(match.value);unknown=true }
            cursor=match.range.last+1
        }
        ipa.append(text,cursor,text.length);ru.append(text,cursor,text.length)
        return Reading(ipa.toString(),ru.toString().takeIf { known },unknown)
    }

    companion object {
        // Treat codes, ordinals and combining marks as part of the word. Otherwise
        // "1st" ends with the dictionary reading for "street" and "Café" loses its accent.
        private val words = Regex("""[\p{L}\p{M}\p{N}]+(?:['’‘][\p{L}\p{M}\p{N}]+)*""")
        private val phones = mapOf(
            "AA" to ("ɑ" to "а"),
            "AE" to ("æ" to "э"),
            "AH" to ("ʌ" to "а"),
            "AO" to ("ɔ" to "о"),
            "AW" to ("aʊ" to "ау"),
            "AY" to ("aɪ" to "ай"),
            "B" to ("b" to "б"),
            "CH" to ("tʃ" to "ч"),
            "D" to ("d" to "д"),
            "DH" to ("ð" to "з"),
            "EH" to ("ɛ" to "э"),
            "ER" to ("ɝ" to "эр"),
            "EY" to ("eɪ" to "эй"),
            "F" to ("f" to "ф"),
            "G" to ("ɡ" to "г"),
            "HH" to ("h" to "х"),
            "IH" to ("ɪ" to "и"),
            "IY" to ("i" to "и"),
            "JH" to ("dʒ" to "дж"),
            "K" to ("k" to "к"),
            "L" to ("l" to "л"),
            "M" to ("m" to "м"),
            "N" to ("n" to "н"),
            "NG" to ("ŋ" to "нг"),
            "OW" to ("oʊ" to "оу"),
            "OY" to ("ɔɪ" to "ой"),
            "P" to ("p" to "п"),
            "R" to ("ɹ" to "р"),
            "S" to ("s" to "с"),
            "SH" to ("ʃ" to "ш"),
            "T" to ("t" to "т"),
            "TH" to ("θ" to "т"),
            "UH" to ("ʊ" to "у"),
            "UW" to ("u" to "у"),
            "V" to ("v" to "в"),
            "W" to ("w" to "у"),
            "Y" to ("j" to "й"),
            "Z" to ("z" to "з"),
            "ZH" to ("ʒ" to "ж"),
        )
    }
}
