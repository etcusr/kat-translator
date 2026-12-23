package org.openoffline.translator.android

import java.util.Locale

/** Exact scale review and narrow final-text restoration, parity with Apple. Unsupported forms opt out. */
internal object VoxChineseScale {
    private val chinese=Regex("""(?<![A-Za-z\p{Nd}.,:/+\-−－负負])([0-9]{1,9}(?:\.[0-9]{1,4})?)([万萬亿億])(?=[元人件条條])""")
    private val russian=Regex("""(?i)(?<![\p{L}\p{Nd}.,:/+\-−])([0-9]{1,9}(?:,[0-9]{1,4})?)\h+(тысяч(?:а|и)?|тыс\.?|миллион(?:а|ов)?|млн\.?|миллиард(?:а|ов)?|млрд\.?)(?![\p{L}\p{Nd}])""")
    private val number=Regex("""[+\-−]?\p{Nd}+(?:[ \u00a0\u202f]\p{Nd}{3}(?!\p{Nd}))*(?:[.,:/]\p{Nd}+)*""")
    private val integer=Regex("""^[0-9]+(?:[ \u00a0\u202f][0-9]{3})*$""")
    private const val scales="万萬亿億"
    private val restoreChinese=Regex("""(?<![A-Za-z\p{Nd}.,:/+\-−－负負])(0\.[0-9]{1,4})([万萬亿億])([元件条條]|人(?!民))""")
    private val restoreRussian=Regex("""(?i)(?<![\p{L}\p{Nd}.,:/+\-−])(0,[0-9]{1,4})\h+(тысяч(?:а|и)?|тыс\.?|миллион(?:а|ов)?|млн\.?|миллиард(?:а|ов)?|млрд\.?)\h+(юаней|человек|единиц|штук|записей|сообщений|строк)(?![\p{L}\p{Nd}])""")
    private const val otherChineseNumbers="一二三四五六七八九十百千万萬亿億零〇两兩负負"
    private const val sentenceSeparators="，,；;！？!?。."
    private val negativeRussian=Regex("""(?i)(?<!\p{L})(?:минус|отрицательн\p{L}*)(?!\p{L})""")
    private val compatibleNouns=mapOf("元" to setOf("юаней"),"人" to setOf("человек"),
        "件" to setOf("единиц","штук"),"条" to setOf("записей","сообщений","строк"),"條" to setOf("записей","сообщений","строк"))
    private fun canonicalFraction(value:String)=value.replace(',','.').trimEnd('0')

    fun restore(answer:String,original:String,source:String,target:String,completeInput:Boolean=true):String {
        if(source!="zh"||target!="ru"||!completeInput||original.length>400||answer.length>1000||
            !original.contains("0.")||!answer.contains("0,")||original.any { it in "\r\n\u0085\u2028\u2029" }||
            answer.any { it in "\r\n\u0085\u2028\u2029" })return answer
        val a=restoreChinese.findAll(original).take(2).singleOrNull()?:return answer
        val b=restoreRussian.findAll(answer).take(2).singleOrNull()?:return answer
        val an=number.findAll(original).take(2).singleOrNull()?:return answer
        val bn=number.findAll(answer).take(2).singleOrNull()?:return answer
        if(an.range!=a.groups[1]!!.range||bn.range!=b.groups[1]!!.range||negativeRussian.containsMatchIn(answer))return answer
        val before=original.substring(0,a.range.first)
        val after=original.substring(a.range.last+1).trimEnd().let{ if(it.endsWith("。")||it.endsWith("."))it.dropLast(1)else it }
        if((before+after).any { it in otherChineseNumbers||it in sentenceSeparators||it in "+-−－" })return answer
        val coefficient=a.groupValues[1];val targetCoefficient=b.groupValues[1]
        val unit=a.groupValues[3];val noun=b.groupValues[3].lowercase(Locale.ROOT)
        if(compatibleNouns[unit]?.contains(noun)!=true||canonicalFraction(coefficient)!=canonicalFraction(targetCoefficient))return answer
        val sourceZeros=if(a.groupValues[2] in "万萬")4 else 8
        val marker=b.groupValues[2].lowercase(Locale.ROOT)
        val targetZeros=if(marker.startsWith("тыс"))3 else if(marker.startsWith("миллиард")||marker.startsWith("млрд"))9 else 6
        if(sourceZeros==targetZeros)return answer
        val amount=expanded(coefficient,sourceZeros)?:return answer
        val value=amount.toIntOrNull()?:return answer
        if(value<100||value%10!=0)return answer
        val values=expected(original)?:return answer
        if(values!=listOf(amount)||mismatch(values,answer)!=true)return answer
        val grouped=amount.reversed().chunked(3).joinToString(" ").reversed()
        val result=answer.replaceRange(b.groups[1]!!.range.first,b.groups[2]!!.range.last+1,grouped)
        return if(mismatch(values,result)==false)result else answer
    }

    private fun expanded(coefficient:String,zeros:Int):String? {
        val parts=coefficient.replace(',','.').split('.')
        if(parts.size>2)return null
        val fraction=parts.getOrElse(1){""}
        if(fraction.length>zeros)return null
        return (parts[0]+fraction+"0".repeat(zeros-fraction.length)).trimStart('0').ifEmpty{"0"}
    }
    private fun replace(text:String,chineseSide:Boolean):Pair<String,Int>? {
        val matches=(if(chineseSide)chinese else russian).findAll(text).take(65).toList()
        if(matches.size>64)return null
        val changed=StringBuilder(text)
        for(match in matches.asReversed()) {
            val marker=match.groupValues[2].lowercase(Locale.ROOT)
            val zeros=if(chineseSide)if(marker=="万"||marker=="萬")4 else 8
                else if(marker.startsWith("тыс"))3 else if(marker.startsWith("миллиард")||marker.startsWith("млрд"))9 else 6
            val amount=expanded(match.groupValues[1],zeros)?:return null
            changed.replace(match.range.first,match.range.last+1,amount)
        }
        return changed.toString() to matches.size
    }
    private fun figures(text:String):List<String>? {
        val matches=number.findAll(text).take(257).toList()
        if(matches.isEmpty()||matches.size>256)return null
        return matches.map {
            if(!integer.matches(it.value))return null
            it.value.filterNot(Char::isWhitespace).trimStart('0').ifEmpty{"0"}
        }.sorted()
    }
    fun expected(text:String):List<String>? {
        if(text.length>65_536||text.none { it in scales })return null
        val (normalized,count)=replace(text,true)?:return null
        if(count==0||normalized.any { it in scales })return null
        return figures(normalized)
    }
    fun mismatch(expected:List<String>,translation:String):Boolean? {
        if(translation.length>65_536)return null
        val (normalized,_)=replace(translation,false)?:return null
        val actual=figures(normalized)?:return null
        return if(actual.size==expected.size)actual!=expected else null
    }
}
