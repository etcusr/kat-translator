package org.openoffline.translator.inference

import com.ibm.icu.text.RuleBasedNumberFormat
import com.ibm.icu.util.ULocale
import java.text.ParsePosition
import java.util.Locale

/** Review-only canonical spelled cardinal amount normalization, using the
 * already-bundled ICU number formatter. Do not accept partial or ambiguous parses. */
object VoxSpokenAmount {
    private val words = Regex("""[\p{L}\p{M}]+""")
    private val units = mapOf(
        "en" to Regex("""(?<!\p{L})(?:dollars?|euros?|rubles?|roubles?|dongs?|kilograms?|kilos?|tickets?|bottles?|box(?:es)?|applications?|points?)(?!\p{L})""",RegexOption.IGNORE_CASE),
        "ru" to Regex("""(?<!\p{L})(?:доллар(?:а|ов)?|евро|рубл(?:ь|я|ей)|донг(?:а|ов)?|килограмм(?:а|ов)?|билет(?:а|ов)?|бутыл(?:ка|ки|ок)|короб(?:ка|ки|ок)|заяв(?:ка|ки|ок)|балл(?:а|ов)?)(?!\p{L})""",RegexOption.IGNORE_CASE),
    )
    private fun formatter(lang:String)=RuleBasedNumberFormat(ULocale(if(lang=="en")"en_US" else "ru_RU"),RuleBasedNumberFormat.SPELLOUT).apply { setLenientParseMode(false) }
    private fun vocabulary(lang:String):Set<String> {
        val f=formatter(lang)
        val seeds=(0..19).toList()+(20..90 step 10).toList()+(100..900 step 100).toList()+listOf(1000,2000,5000,1000000)
        return seeds.flatMap { n -> words.findAll(f.format(n.toLong()).lowercase(Locale.ROOT)).map{it.value}.toList() }.toSet()+
            if(lang=="en") setOf("and","negative","minus") else setOf("минус")
    }
    private val englishWords by lazy { vocabulary("en") }
    private val russianWords by lazy { vocabulary("ru") }
    private fun canonical(text:String,lang:String)=words.findAll(text.lowercase(Locale.ROOT)).map{it.value}
        .filter{lang!="en" || it!="and"}.joinToString(" ")

    fun review(text:String,lang:String,partner:String):String {
        if(!((lang=="en" && partner=="ru") || (lang=="ru" && partner=="en")))return text
        val markers=units.getValue(lang).findAll(text).take(65).toList()
        if(markers.isEmpty() || markers.size>64)return text
        // Only a word separated from its unit by a supported gap can be a
        // spelled amount. Avoid constructing ICU parsers for digit-only prices.
        var parser:RuleBasedNumberFormat?=null
        var changed=text
        for(marker in markers.asReversed()) {
            var last=marker.range.first-1
            while(last>=0 && text[last].isWhitespace())last--
            if(last<0 || text[last].isDigit())continue
            val vocab=if(lang=="en")englishWords else russianWords
            val from=maxOf(0,marker.range.first-160)
            val prefix=text.substring(from,marker.range.first)
            val tokens=words.findAll(prefix).toList()
            var cursor=prefix.length
            var start=cursor
            var count=0
            var invalid=false
            for(token in tokens.asReversed()) {
                val end=token.range.last+1
                val gap=prefix.substring(end,cursor)
                if(token.value.lowercase(Locale.ROOT) !in vocab || !gap.all{(it.isWhitespace() && it!='\n' && it!='\r') || it in "-‐‑"})break
                cursor=token.range.first;start=cursor;count++
                if(count>10){invalid=true;break}
            }
            if(count==0 || invalid || (start==0 && from!=0))continue
            // "and" after a previous unit joins amounts, not the next cardinal.
            if(lang=="en") {
                val first=tokens.indexOfFirst{it.range.first==start}
                if(first>0 && first+1<tokens.size && tokens[first].value.equals("and",true) &&
                    units.getValue(lang).matches(tokens[first-1].value))start=tokens[first+1].range.first
            }
            val original=prefix.substring(start).trim()
            // A leading singular thousand may omit "одна"; full strict
            // parsing and canonical roundtrip still have to agree.
            val initial=original.lowercase(Locale.ROOT)
            val parseText=if(lang=="ru" && (initial=="тысяча" || initial.startsWith("тысяча "))) "одна $original" else original
            val pos=ParsePosition(0)
            val f=parser ?: formatter(lang).also { parser=it }
            val number=f.parse(parseText,pos) ?: continue
            val n=number.toLong()
            if(pos.index!=parseText.length || n !in 1L..9_999_999L || number.toDouble()!=n.toDouble() ||
                canonical(parseText,lang)!=canonical(f.format(n),lang))continue
            changed=changed.replaceRange(from+start,marker.range.first,"$n ")
        }
        return changed
    }
}
