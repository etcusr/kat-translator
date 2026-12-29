package org.openoffline.translator.android

import java.util.Locale

/** Conservative checks for the travel pair. Do not invent a denomination for a bare number. */
internal object VoxAmounts {
    private val units = listOf("один","два","три","четыре","пять","шесть","семь","восемь","девять")
    private val tens = listOf("десять","двадцать","тридцать","сорок","пятьдесят","шестьдесят","семьдесят","восемьдесят","девяносто")
    private val hundreds = listOf("сто","двести","триста","четыреста","пятьсот","шестьсот","семьсот","восемьсот","девятьсот")
    private val numbers = buildMap<String,Int> {
        units.forEachIndexed { i,s -> put(s,i+1) }
        tens.forEachIndexed { i,s -> put(s,10*(i+1)) }
        hundreds.forEachIndexed { i,s -> put(s,100*(i+1)) }
        put("одна",1); put("две",2)
    }
    private val digits = listOf("không","một","hai","ba","bốn","năm","sáu","bảy","tám","chín")
    private val vietUnit = digits.drop(1).joinToString("|")
    private val viet = Regex("(?<![\\p{L}\\d])($vietUnit) (trăm|mươi)(?: ($vietUnit|lăm|mốt|tư|rưỡi))? (nghìn|ngàn)\\b", RegexOption.IGNORE_CASE)
    private val rus = Regex("(?<![\\p{L}\\d])((?:(?:${numbers.keys.joinToString("|")}) ){1,3})тысяч(?:у|и|а)?\\b",RegexOption.IGNORE_CASE)
    private val viHundreds = Regex("(?<![\\p{L}\\d])($vietUnit) trăm ($vietUnit) mươi(?: ($vietUnit|lăm|mốt|tư))? (nghìn|ngàn)\\b", RegexOption.IGNORE_CASE)
    private val clock = Regex("(?<!\\d)([01]?\\d|2[0-3]):([0-5]\\d)(?!\\d)")
    private val number = Regex("(?<![\\d.,])(?:\\d{1,3}(?:[ .,\\u00a0\\u202f]\\d{3}){1,3}|\\d{1,12})(?!\\d|[.,]\\d)")
    private val decimal = Regex("""(?<![\d.,])(?:\d{1,3}(?:[ .,\u00a0\u202f]\d{3})+|\d+)[.,]\d{1,2}(?!\d|[.,]\d)""")
    private val compoundAmount = Regex("""(?iu)\b(?:triệu|tỷ|tỉ|миллион\p{L}*|миллиард\p{L}*|млн|млрд)\b""")
    private val codeBefore = Regex("""(?:^|[^\p{L}])(?:[A-Z]{3}|(?iu:номер|код|артикул|mã|số))\h*[:#№]?$""")
    private val bareAmountEnd = Regex("""^\s*(?:$|[.,!?;…](?=\s|$)|[»”")\]])""")
    private val thousand = Regex("^\\s*(тысяч(?:и|а|у)?|тыс\\.?|nghìn|ngàn)(?!\\p{L})",RegexOption.IGNORE_CASE)
    private val currency = Regex("(?<!\\p{L})(?:донг(?:а|ов|и)?|đồng|vnd|₫|рубл(?:ь|я|ей|и)|rúp|rub|₽|доллар(?:а|ов|ы)?|đô la|usd|[$]|евро|eur|euro|€|юан(?:ь|я|ей|и)|nhân dân tệ|cny|¥|бат(?:а|ов)?|baht|thb|฿)(?!\\p{L})",RegexOption.IGNORE_CASE)
    private val codes=setOf("VND","USD","RUB","EUR","CNY","THB")
    private val gram = Regex("^\\s*(?:грамм(?:ов|а)?|гам|gram|gam|г|g)(?!\\p{L})",RegexOption.IGNORE_CASE)
    private val percent = Regex("^\\s*(?:%|процент(?:ов|а)?\\b|phần trăm\\b)",RegexOption.IGNORE_CASE)
    private fun currencyId(s:String) = when(val w=s.lowercase(Locale.ROOT)) {
        "đồng","vnd","₫" -> "VND"
        "rúp","rub","₽" -> "RUB"
        "đô la","usd","$" -> "USD"
        "евро","eur","euro","€" -> "EUR"
        "nhân dân tệ","cny","¥" -> "CNY"
        "baht","thb","฿" -> "THB"
        else -> when {
            w.startsWith("донг")->"VND"
            w.startsWith("рубл")->"RUB"
            w.startsWith("доллар")->"USD"
            w.startsWith("юан")->"CNY"
            else -> "THB"
        }
    }

    /** Parse only decreasing magnitudes followed by an explicit multiplier. */
    fun spellings(source:String, lang:String):String {
        if (lang=="ru") return rus.replace(source) { m ->
            val values=m.groupValues[1].trim().lowercase(Locale.ROOT).split(" ").map { numbers.getValue(it) }
            if (values.zipWithNext().any { (x,y) -> x<20 || x.toString().length<=y.toString().length }) m.value
            else values.sum().toString()+" 000"
        }
        val expanded=viHundreds.replace(source) { m ->
            val g=m.groupValues.map { it.lowercase(Locale.ROOT) }
            val units=when (val last=g[3]) {
                ""->0
                "lăm"->5
                "mốt"->1
                "tư"->4
                else->digits.indexOf(last)
            }
            (digits.indexOf(g[1])*100+digits.indexOf(g[2])*10+units).toString()+".000"
        }
        return viet.replace(expanded) { m ->
            val a=digits.indexOf(m.groupValues[1].lowercase(Locale.ROOT))
            val hundred=m.groupValues[2].equals("trăm",true)
            val b=m.groupValues[3].lowercase(Locale.ROOT)
            val tail=when(b) {
                ""->0
                "rưỡi"->if(hundred) 50 else 5
                "lăm"->5
                "mốt"->1
                "tư"->4
                else->digits.indexOf(b)
            }
            if (hundred && b!="" && b!="rưỡi") m.value
            else (a*(if(hundred)100 else 10)+tail).toString()+".000"
        }
    }

    // Both −500 VND and −₫500 carry a sign. A dash between figures is a range.
    private fun amountPrefix(text:String, n:MatchResult):Pair<String?,Boolean> {
        val raw=text.substring(maxOf(n.range.first-16,0),n.range.first).trimEnd()
        val signed=raw.lastOrNull()?.let { it in "+−-" } == true
        val prefix=if(signed)raw.dropLast(1).trimEnd() else raw
        val marker=currency.findAll(prefix).lastOrNull()?.takeIf {
            it.range.last==prefix.lastIndex && (it.value.length==1 || it.value.uppercase(Locale.ROOT) in codes)
        }
        val before=if(signed || marker==null)raw else prefix.substring(0,marker.range.first).trimEnd()
        val negative=before.lastOrNull()?.let { it in "−-" } == true && before.dropLast(1).trimEnd().lastOrNull()?.isDigit()!=true
        return marker?.value to negative
    }

    private data class Value(val amount:Long,val kind:String)
    private fun values(text:String):List<Value> = buildList {
        for (n in number.findAll(text)) {
            val suffix=text.substring(n.range.last+1,minOf(text.length,n.range.last+38))
            val scale=thousand.find(suffix)?.value.orEmpty()
            val rest=suffix.drop(scale.length).trimStart()
            val (prefix,negative)=amountPrefix(text,n)
            val symbol=currency.find(rest)?.takeIf { it.range.first==0 }?.value ?: prefix
            val v=n.value.filter { it in '0'..'9' }.toLongOrNull() ?: continue
            val kind=when {
                symbol!=null -> currencyId(symbol)
                scale.isNotEmpty() -> "K"
                percent.containsMatchIn(rest) -> "%"
                gram.containsMatchIn(rest) -> "g"
                else -> ""
            }
            val amount=if(scale.isEmpty())v else v*1000
            add(Value(if(negative)-amount else amount, kind))
        }
    }
    private fun clocks(text:String) = clock.findAll(text).map { it.value.padStart(5,'0') }.sorted().toList()

    // Restore a missing unit only if a single explicit VND amount has one exact numeric counterpart.
    // Never replace a different currency or attach a unit when the numbers are ambiguous.
    fun restoreDong(source: String, result: String, to: String): String {
        if (currency.containsMatchIn(result) || currency.findAll(source).count()!=1) return result
        val only=values(source).singleOrNull() ?: return result
        if (only.kind!="VND" || only.amount<0 || decimal.containsMatchIn(source) || compoundAmount.containsMatchIn(source)) return result
        val out=values(result).singleOrNull() ?: return result
        if (only.amount!=out.amount || (out.kind!="" && out.kind!="K")) return result
        val n=number.find(result) ?: return result
        val end=n.range.last+1
        val pos=end+(thousand.find(result.substring(end))?.value?.length ?: 0)
        val suffix=result.substring(pos)
        val before=result.substring(0,n.range.first).trimEnd()
        // A following word could be any unit or count noun. Do not rely on a
        // denylist, or turn e.g. "500 мл" and "JPY 500" into VND prices.
        if (!bareAmountEnd.containsMatchIn(suffix) || codeBefore.containsMatchIn(before) ||
            result.getOrNull(n.range.first-1)?.isLetterOrDigit()==true ||
            before.lastOrNull()?.let { it in "#№" }==true ||
            before.lastOrNull()?.category==CharCategory.CURRENCY_SYMBOL ||
            decimal.containsMatchIn(result) || compoundAmount.containsMatchIn(result)) return result
        val unit=if(to=="vi") " đồng" else when {
            out.kind=="K" || out.amount%100 in 11L..14L -> " донгов"
            out.amount%10==1L -> " донг"
            out.amount%10 in 2L..4L -> " донга"
            else -> " донгов"
        }
        return result.substring(0,pos)+unit+result.substring(pos)
    }

    /** Warn rather than changing a number to match an unrelated amount in the sentence. */
    fun mismatch(source:String,translated:String):Boolean {
        if (source.isBlank() || translated.isBlank()) return false
        if (clocks(source)!=clocks(translated)) return true
        val expected=values(source)
        val actual=values(translated).toMutableList()
        if (currency.containsMatchIn(source) || currency.containsMatchIn(translated)) {
            fun cents(text:String) = decimal.findAll(text).map {
                val parts=it.value.split(Regex("[.,]"))
                val sign=if(amountPrefix(text,it).second)"-" else ""
                sign+parts.dropLast(1).joinToString("").filter(Char::isDigit)+"."+parts.last().padEnd(2,'0')
            }.sorted().toList()
            if (cents(source)!=cents(translated)) return true
        } else if (expected.isEmpty() && actual.isEmpty()) return false
        // A decimal amount or currency written before the digits can be outside the integer parser.
        fun symbols(text:String) = currency.findAll(text).filter { it.value.lowercase(Locale.ROOT)!="đồng" ||
            text.substring(maxOf(0,it.range.first-2),it.range.first).trimEnd().lastOrNull()?.isDigit()==true ||
            text.substring(maxOf(0,it.range.first-10),it.range.first).trimEnd().let { prev ->
                prev.endsWith("nghìn",true) || prev.endsWith("ngàn",true)
            }
        }.map { currencyId(it.value) }.sorted().toList()
        if (symbols(source)!=symbols(translated)) return true
        for (item in expected.filter { it.kind!="" && it.kind!="K" }) {
            if (!actual.remove(item)) return true
        }
        for (item in expected.filter { it.kind=="K" || (it.kind=="" && kotlin.math.abs(it.amount)>=1000) }) {
            if (!actual.remove(Value(item.amount,"K")) && !actual.remove(Value(item.amount,""))) return true
        }
        return actual.any { it.kind!="" || kotlin.math.abs(it.amount)>=1000 }
    }
}
