package org.openoffline.translator.android

import org.openoffline.translator.inference.VoxSpokenAmount
import java.util.Locale

/** Conservative EN/RU review of explicit time and amount markers. Do not compare
 * unrelated bare numbers or claim an unsupported word form is a mismatch. */
internal object VoxNumericReview {
    private val aliases=mapOf(
        "$" to "USD","usd" to "USD","dollar" to "USD","dollars" to "USD","доллар" to "USD","доллара" to "USD","долларов" to "USD",
        "€" to "EUR","eur" to "EUR","euro" to "EUR","euros" to "EUR","евро" to "EUR",
        "₽" to "RUB","rub" to "RUB","rouble" to "RUB","roubles" to "RUB","ruble" to "RUB","rubles" to "RUB","рубль" to "RUB","рубля" to "RUB","рублей" to "RUB","руб" to "RUB",
        "₫" to "VND","vnd" to "VND","dong" to "VND","dongs" to "VND","донг" to "VND","донга" to "VND","донгов" to "VND","đồng" to "VND",
        "kg" to "kg","kilo" to "kg","kilos" to "kg","kilogram" to "kg","kilograms" to "kg","кг" to "kg","килограмм" to "kg","килограмма" to "kg","килограммов" to "kg",
        "ticket" to "ticket","tickets" to "ticket","билет" to "ticket","билета" to "ticket","билетов" to "ticket",
        "bottle" to "bottle","bottles" to "bottle","бутылка" to "bottle","бутылки" to "bottle","бутылок" to "bottle",
        "box" to "box","boxes" to "box","коробка" to "box","коробки" to "box","коробок" to "box",
        "application" to "application","applications" to "application","заявка" to "application","заявки" to "application","заявок" to "application",
        "point" to "point","points" to "point","балл" to "point","балла" to "point","баллов" to "point"
    )
    private val marker=Regex(aliases.keys.sortedByDescending{it.length}.joinToString("|"){Regex.escape(it)}+"(?!\\p{L})",RegexOption.IGNORE_CASE)
    private val prefixMarker=Regex("""(?<!\p{L})(?:USD|EUR|RUB|VND|[$€₽₫])$""",RegexOption.IGNORE_CASE)
    private fun amountPairs(text:String):List<String> {
        val pairs=ArrayList<String>()
        val matches=VoxCurrencyAssociation.digits.findAll(text).take(257).toList()
        if(matches.size>256)return emptyList()
        for(match in matches) {
            val start=maxOf(0,match.range.first-12)
            val before=text.substring(start,match.range.first).trimEnd()
            val after=text.substring(match.range.last+1,minOf(text.length,match.range.last+36)).trimStart()
            val suffix=marker.find(after)?.takeIf{it.range.first==0}?.value?.lowercase(Locale.ROOT)?.let{aliases[it]}
            val prefixMatch=prefixMarker.find(before)
            val prefix=prefixMatch?.value?.lowercase(Locale.ROOT)?.let{aliases[it]}
            // Do not guess if the same number is next to two different units.
            if(suffix!=null && prefix!=null && suffix!=prefix)return emptyList()
            val kind=suffix ?: prefix ?: continue
            val value=VoxCurrencyAssociation.normalizeNumber(text,match,prefixMatch?.let { start+it.range.first }) ?: continue
            pairs.add("$kind:$value")
        }
        return pairs.sorted()
    }

    // Explicit matching quantity/deadline inequality types, not generic
    // negations. Preserve parity with the Apple review; do not infer missing
    // or paraphrased markers.
    private val boundPhrases=listOf(
        """\b(?:at\h+least|no\h+less\h+than)\b""" to """\b(?:не\h+(?:менее|меньше)|как\h+минимум|по\h+меньшей\h+мере)\b""",
        """\b(?:at\h+most|no\h+more\h+than)\b""" to """\b(?:не\h+(?:более|больше)|как\h+максимум)\b""",
        """\b(?:at\h+the\h+latest|no\h+later\h+than)\b""" to """\bне\h+(?:позднее|позже)\b""",
        """\b(?:at\h+the\h+earliest|no\h+earlier\h+than)\b""" to """\bне\h+(?:ранее|раньше)\b"""
    ).map{ (en,ru)-> Regex(en,RegexOption.IGNORE_CASE) to Regex(ru,RegexOption.IGNORE_CASE) }
    private fun bounds(text:String,lang:String):List<Int> = boundPhrases.flatMapIndexed { i,(en,ru) ->
        (if(lang=="en")en else ru).findAll(text).map { i }.toList()
    }
    private fun snapshot(text:String,language:String,partner:String):Triple<List<String>,List<String>,List<Int>> {
        val normalized=VoxSpokenAmount.review(VoxSpokenClock.review(text,language,partner),language,partner)
        return Triple(VoxSpokenClock.times(normalized),amountPairs(normalized),bounds(normalized,language))
    }

    class Expected internal constructor(private val times:List<String>,private val amounts:List<String>,
                                         private val bounds:List<Int>,private val source:String,private val target:String,
                                         private val chineseScale:List<String>?=null,private val exactCount:VoxExactCount.Count?=null) {
        fun mismatch(translation:String):Boolean {
            if(chineseScale!=null)return VoxChineseScale.mismatch(chineseScale,translation)==true
            val (actualTimes,actualAmounts,actualBounds)=snapshot(translation,target,source)
            val exactMismatch=exactCount?.let{VoxExactCount.mismatch(it,translation,target)}
            return (times.isNotEmpty() && times.size==actualTimes.size && times!=actualTimes) ||
                (exactMismatch ?: (amounts.isNotEmpty() && amounts.size==actualAmounts.size && amounts!=actualAmounts)) ||
                (bounds.isNotEmpty() && bounds.size==actualBounds.size && bounds!=actualBounds)
        }
    }

    fun expected(text:String,source:String,target:String):Expected? {
        if(source=="zh"&&target=="ru")return VoxChineseScale.expected(text)?.let {
            Expected(emptyList(),emptyList(),emptyList(),source,target,it)
        }
        if(!((source=="ru"&&target=="en")||(source=="en"&&target=="ru")))return null
        val (times,amounts,bounds)=snapshot(text,source,target)
        val exact=VoxExactCount.expected(text,source,target)
        if(times.isEmpty()&&amounts.isEmpty()&&bounds.isEmpty()&&exact==null)return null
        return Expected(times,amounts,bounds,source,target,exactCount=exact)
    }
}
