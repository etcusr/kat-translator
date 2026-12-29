package org.openoffline.translator.android

import java.util.Locale

/** Conservative parity with Apple VoxReview: flag swapped explicit amounts,
 * not reordered pairs. An ambiguous currency/number adjacency is not a match. */
internal object VoxCurrencyAssociation {
    internal val digits = Regex("""(?<!\d)(?:(?<!\p{L})[+−-]\h*)?\d+(?:[ \u00a0\u202f]\d{3}(?!\d))*(?:[.,:/]\d+)*""")
    private val currencyToken = Regex("""[$€₽₫£¥]|[\p{L}\p{M}]+""")
    private val numeric = Regex("""^[+-]?\d+(?:\.\d+)?$""")
    private val currencyNames = mapOf(
        "$" to "$", "usd" to "$", "dollar" to "$", "dollars" to "$",
        "доллар" to "$", "доллара" to "$", "долларов" to "$",
        "€" to "€", "eur" to "€", "euro" to "€", "euros" to "€", "евро" to "€",
        "₽" to "₽", "rub" to "₽", "ruble" to "₽", "rubles" to "₽",
        "rouble" to "₽", "roubles" to "₽", "руб" to "₽", "рубль" to "₽", "рубля" to "₽", "рублей" to "₽",
        "₫" to "₫", "vnd" to "₫", "đồng" to "₫", "донг" to "₫", "донга" to "₫", "донгов" to "₫", "dong" to "₫", "dongs" to "₫",
        "£" to "£", "gbp" to "£", "¥" to "¥",
    )

    private fun previousOnLine(text:String, start:Int):Int {
        var index=start-1
        while(index>=0 && (text[index]=='\t' || text[index].category==CharCategory.SPACE_SEPARATOR))index--
        return index
    }

    internal fun normalizeNumber(text:String, match:MatchResult, prefixStart:Int?):String? {
        val token=match.value
        // A sign can precede either the number or the currency prefix.
        // A dash following another number, as in $10 -$12, separates a range.
        val inner=match.range.first.takeIf { token.first() in "+−-" }
        val outer=prefixStart?.let { previousOnLine(text,it) }?.takeIf {
            it>=0 && text[it] in "+−-" && text.getOrNull(it-1)?.isLetter()!=true
        }
        if(inner!=null && outer!=null)return null
        val sign=inner ?: outer
        val negative=sign!=null && text[sign]!='+' && text.getOrNull(previousOnLine(text,sign))?.isDigit()!=true
        val unsigned=if(inner==null)token else token.drop(1)
        var number=unsigned.filterNot(Char::isWhitespace).replace(',','.')
        if(negative)number="-$number"
        val parts=number.split('.')
        val leadingDigits=parts[0].removePrefix("+").removePrefix("-")
        val separators=token.filter { it=='.' || it==',' }.toSet()
        // A thousands group has a short nonzero leading group and one
        // consistent separator; explicit decimal fractions must stay decimal.
        if(parts.size>1 && separators.size==1 && leadingDigits.length in 1..3 &&
            !leadingDigits.startsWith("0") && parts.drop(1).all { it.length==3 }) {
            number=parts.joinToString("")
        } else if(parts.size>2 && parts.drop(1).dropLast(1).all { it.length==3 }) {
            number=parts.dropLast(1).joinToString("")+"."+parts.last()
        }
        if(number.contains('.') && number.count{ it=='.' }==1 && !number.contains('/')) {
            number=number.trimEnd('0').trimEnd('.')
        }
        return number.takeIf { numeric.matches(it) }
    }

    private val explicitISO=setOf("USD","EUR","GBP","RUB","VND","THB","CAD","AUD","NZD","SGD","HKD","JPY","CNY","CHF",
        "PLN","CZK","AED","SAR","MYR","INR","PHP","SEK","NOK","KRW")

    private fun amounts(text:String, isoOnly:Boolean=false):List<String>? {
        val tokens=currencyToken.findAll(text)
        if(isoOnly && tokens.any { it.value !in explicitISO && currencyNames.containsKey(it.value.lowercase(Locale.ROOT)) })return null
        val markers=currencyToken.findAll(text).mapNotNull{ match ->
            if(isoOnly)match.value.takeIf{it in explicitISO}?.let{match.range to it}
            else currencyNames[match.value.lowercase(Locale.ROOT)]?.let{ match.range to it }
        }.take(65).toList()
        if(markers.size>64 || markers.map { it.second }.toSet().size<2) return null
        val numbers=digits.findAll(text).take(257).toList()
        if(numbers.size>256 || (isoOnly && numbers.size!=markers.size)) return null
        val used=hashSetOf<Int>()
        return markers.map { (marker,symbol) ->
            val adjacent=numbers.withIndex().filter { (_,result) ->
                val n=result.range
                val (first,last)=when {
                    n.last<marker.first -> n.last+1 to marker.first
                    marker.last<n.first -> marker.last+1 to n.first
                    else -> return@filter false
                }
                last-first<=8 && text.substring(first,last).all(Char::isWhitespace)
            }
            val (i,n)=adjacent.singleOrNull() ?: return null
            if(!used.add(i))return null
            val amount=normalizeNumber(text,n,marker.first.takeIf { it<n.range.first }) ?: return null
            "$symbol:$amount"
        }.sorted()
    }

    fun needsCheck(source:String):Boolean = source.any(Char::isDigit) &&
        (amounts(source,isoOnly=true)!=null || amounts(source)!=null)

    fun mismatch(source:String,translation:String):Boolean {
        if(source.none(Char::isDigit) || translation.none(Char::isDigit))return false
        val isoLeft=amounts(source,isoOnly=true)
        val isoRight=amounts(translation,isoOnly=true)
        if(isoLeft!=null && isoRight!=null && isoLeft!=isoRight)return true
        val left=amounts(source) ?: return false
        val right=amounts(translation) ?: return false
        return left!=right
    }
}
