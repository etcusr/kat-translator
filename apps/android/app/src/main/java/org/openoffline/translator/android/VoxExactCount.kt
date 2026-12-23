package org.openoffline.translator.android

import java.util.Locale

/** Narrow final-only RU→EN count restoration. Keep in parity with OfflineCore. */
internal object VoxExactCount {
    data class Count(val value:Int,val unit:String)
    private data class EnglishCount(val count:Count?,val unit:String,val raw:String,val range:IntRange)
    private val thousands=mapOf("тысяча" to 1000,"тысячу" to 1000,"одна тысяча" to 1000,"одну тысячу" to 1000,"две тысячи" to 2000,"три тысячи" to 3000,"четыре тысячи" to 4000,"пять тысяч" to 5000,"шесть тысяч" to 6000,"семь тысяч" to 7000,"восемь тысяч" to 8000,"девять тысяч" to 9000)
    private val hundreds=mapOf("сто" to 100,"двести" to 200,"триста" to 300,"четыреста" to 400,"пятьсот" to 500,"шестьсот" to 600,"семьсот" to 700,"восемьсот" to 800,"девятьсот" to 900)
    private val tens=mapOf("двадцать" to 20,"тридцать" to 30,"сорок" to 40,"пятьдесят" to 50,"шестьдесят" to 60,"семьдесят" to 70,"восемьдесят" to 80,"девяносто" to 90)
    private val teens=mapOf("десять" to 10,"одиннадцать" to 11,"двенадцать" to 12,"тринадцать" to 13,"четырнадцать" to 14,"пятнадцать" to 15,"шестнадцать" to 16,"семнадцать" to 17,"восемнадцать" to 18,"девятнадцать" to 19)
    private val ones=mapOf("один" to 1,"одна" to 1,"одну" to 1,"два" to 2,"две" to 2,"три" to 3,"четыре" to 4,"пять" to 5,"шесть" to 6,"семь" to 7,"восемь" to 8,"девять" to 9)
    private val ruBlocked=setOf("не","нет","без","минус","от","до","около","примерно",
        "приблизительно","почти","свыше","более","менее","больше","меньше","ноль","нуль","первый","второй","третий","и","или","из","наоборот","плюс","ещё","еще","минимум","максимум","неболее","почти","порядка","примерно","суммарно")
    private val enBlocked=setOf("no","not","never","without","minus","negative","about","approximately",
        "around","almost","over","under","between","less","more","zero","one","two","three","four","five","six",
        "seven","eight","nine","ten","eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen",
        "nineteen","twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety","hundred","thousand","million",
        "billion","half","quarter","first","second","third","and","or","plus","another","additional","minimum","maximum","nearly","roughly","per","each")

    private val units=mapOf("boxes" to listOf("коробка","коробки","коробок"),
        "applications" to listOf("заявка","заявки","заявок"),"points" to listOf("балл","балла","баллов"))
    private val numericWords=thousands.keys.flatMap{it.split(" ")}.toSet()+hundreds.keys+tens.keys+teens.keys+ones.keys
    private val words=Regex("""[\p{L}\p{M}]+""")
    private val digits=Regex("""\p{Nd}+(?:[.,:/]\p{Nd}+)*""")
    private val englishCount=Regex("""(?<![\p{L}\p{Nd}.,:/+−-])([0-9]{1,4}(?:,[0-9]{1,3})?)\h+(boxes|applications|points)(?![\p{L}\p{Nd}])""",RegexOption.IGNORE_CASE)
    private fun tokens(text:String)=words.findAll(text).map{it.value.lowercase(Locale.ROOT)}.toList()
    private fun clause(text:String):Boolean {
        if(text.length>400 || text.any{it in "\n\r\u000B\u000C\u0085\u2028\u2029"})return false
        val body=text.trim().removeSuffix(".")
        return body.isNotEmpty() && body.all{it.isLetter() || Character.getType(it)==Character.NON_SPACING_MARK.toInt() ||
            Character.getType(it)==Character.COMBINING_SPACING_MARK.toInt() || it.isWhitespace()}
    }
    private fun russian(text:String):Count? {
        if(!clause(text) || text.any{it.isDigit()})return null
        val t=tokens(text)
        val markers=t.indices.filter{i->units.values.any{t[i] in it}}
        val end=markers.singleOrNull() ?: return null
        val unit=units.entries.first{t[end] in it.value}.key
        var start=end
        while(start>0 && t[start-1] in numericWords)start--
        val outside=t.take(start)+t.drop(end+1)
        if(outside.any{w->w in numericWords || w in ruBlocked || listOf("тысяч","миллион","миллиард","триллион","полтор","половин","четверт","двух","трех","трёх","четырех","четырёх","одног","одной","одним","одном","одну","пят","шест","семер","семи","восьм","девят","десят","двадцат","тридцат","сорок","сот","цел","долей").any{w.startsWith(it)}})return null
        var i=start
        var value=0
        if(end-i>=2) thousands[t[i]+" "+t[i+1]]?.let{value=it;i+=2}
        if(value==0 && i<end) thousands[t[i]]?.let{value=it;i++}
        if(value<1000)return null
        if(i<end)hundreds[t[i]]?.let{value+=it;i++}
        val teen=if(i<end)teens[t[i]] else null
        if(teen!=null){value+=teen;i++}
        else {
            if(i<end)tens[t[i]]?.let{value+=it;i++}
            if(i<end)ones[t[i]]?.let{n->
                val feminine=unit!="points"
                if(n==1 && (if(feminine)t[i] !in listOf("одна","одну") else t[i]!="один"))return null
                if(n==2 && t[i]!=(if(feminine)"две" else "два"))return null
                value+=n;i++
            }
        }
        val form=when{value%100 in 11..14->2;value%10==1->0;value%10 in 2..4->1;else->2}
        if(i!=end || units[unit]?.get(form)!=t[end])return null
        return Count(value,unit)
    }
    private fun english(text:String):EnglishCount? {
        val m=englishCount.findAll(text).singleOrNull() ?: return null
        val n=digits.findAll(text).singleOrNull() ?: return null
        val group=m.groups[1] ?: return null
        if(n.range!=group.range)return null
        val raw=group.value
        val unit=m.groupValues[2].lowercase(Locale.ROOT)
        val outside=text.substring(0,m.range.first)+" "+text.substring(m.range.last+1)
        if(!clause(outside) || tokens(outside).any{it in enBlocked || it in listOf("box","boxes","application","applications","point","points")})return null
        val valid=Regex("""(?:[1-9][0-9]{3}|[1-9],[0-9]{3})""").matches(raw)
        return EnglishCount(if(valid)raw.replace(",","").toIntOrNull()?.let{Count(it,unit)} else null,unit,raw,group.range)
    }
    fun expected(text:String,source:String,target:String):Count? = when {
        source=="ru" && target=="en"->russian(text)
        source=="en" && target=="ru"->english(text)?.count
        else->null
    }
    fun mismatch(expected:Count,translation:String,target:String):Boolean? = when(target){
        "en"->english(translation)?.takeIf{it.unit==expected.unit}?.let{expected!=it.count}
        "ru"->russian(translation)?.takeIf{it.unit==expected.unit}?.let{expected!=it}
        else->null
    }
    fun restore(answer:String,original:String,source:String,target:String,completeInput:Boolean=true):String {
        if(source!="ru" || target!="en" || !completeInput)return answer
        val a=russian(original) ?: return answer
        val b=english(answer) ?: return answer
        if(a.unit!=b.unit || a==b.count)return answer
        val expected=a.value.toString()
        val actual=b.raw.replace(",","")
        if('0' !in expected || actual.length !in 3..4 || expected.filter{it!='0'}.toList().sorted()!=actual.filter{it!='0'}.toList().sorted() ||
            actual.count{it=='0'}>expected.count{it=='0'})return answer
        val replacement=if(',' in b.raw)expected.take(1)+","+expected.drop(1) else expected
        val result=answer.replaceRange(b.range,replacement)
        return if(mismatch(a,result,target)==false)result else answer
    }
}
