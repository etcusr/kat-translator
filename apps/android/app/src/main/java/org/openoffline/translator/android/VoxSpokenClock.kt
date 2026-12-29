package org.openoffline.translator.android

import java.util.Locale

/** RU→EN clause-ending clock expressions, not fractions or durations. */
internal object VoxSpokenClock {
    private val ordinals = mapOf(
        "первого" to 12, "второго" to 1, "третьего" to 2, "четвёртого" to 3, "четвертого" to 3,
        "пятого" to 4, "шестого" to 5, "седьмого" to 6, "восьмого" to 7, "девятого" to 8,
        "десятого" to 9, "одиннадцатого" to 10, "двенадцатого" to 11
    )
    private val ordinal = ordinals.keys.sorted().joinToString("|")
    private val russian = Regex(
        "(?<![\\p{L}\\d])(?:(в|к|до|после|с|около|не\\h+(?:позднее|позже|ранее|раньше)|позднее|позже|ранее|раньше)\\h+половин(?:а|ы|е|у|ой|ою)\\h+($ordinal)|(?:(в|к|до|после|с|около|не\\h+(?:позднее|позже|ранее|раньше)|позднее|позже|ранее|раньше)\\h+)?пол($ordinal))(?:\\h+(утра|дня|вечера|ночи))?(?=\\h*(?:[.,!?;]|$))",
        RegexOption.IGNORE_CASE
    )
    fun prepare(original: String, source: String, target: String, allowUnpunctuatedEnd: Boolean = true): String {
        if(source == "en" && target == "ru") return englishHalfText(original,requiresDaypart=true,allowUnpunctuatedEnd=allowUnpunctuatedEnd)
        if (source != "ru" || target != "en") return original
        return russian.replace(original) { match ->
            if (!allowUnpunctuatedEnd && original.substring(match.range.last + 1).isBlank()) return@replace match.value
            val full = match.groups[2] != null
            val key = match.groups[if (full) 2 else 4]?.value?.lowercase(Locale.ROOT) ?: return@replace match.value
            var hour = ordinals[key] ?: return@replace match.value
            val part=match.groupValues[5].lowercase(Locale.ROOT)
            hour=when(part) {
                ""->hour
                "утра"->{if(hour==12)return@replace match.value;hour}
                "дня"->hour%12+12
                "вечера"->{if(hour==12)return@replace match.value;hour+12}
                "ночи"->{if(hour>5 && hour!=12)return@replace match.value;hour%12}
                else->return@replace match.value
            }
            val cue = if (full) match.groupValues[1] else match.groups[3]?.value ?: "в"
            if(part.isEmpty() && cue.lowercase(Locale.ROOT) in setOf("позднее","позже","ранее","раньше"))return@replace match.value
            "$cue $hour:30"
        }
    }

    private val englishHours=listOf("one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve")
    private val russianHours=mapOf("один" to 1,"одного" to 1,"два" to 2,"двух" to 2,
        "три" to 3,"трёх" to 3,"трех" to 3,"четыре" to 4,"четырёх" to 4,"четырех" to 4,
        "пять" to 5,"пяти" to 5,"шесть" to 6,"шести" to 6,"семь" to 7,"семи" to 7,
        "восемь" to 8,"восьми" to 8,"девять" to 9,"девяти" to 9,"десять" to 10,"десяти" to 10,
        "одиннадцать" to 11,"одиннадцати" to 11,"двенадцать" to 12,"двенадцати" to 12)
    private val englishWhole=Regex("""(?<![\p{L}\d:])(0?[1-9]|1[012]|${englishHours.joinToString("|")})(?:\h*([ap])\.?m\.?|\h+(?:o['’]clock\h+)?in the\h+(morning|afternoon|evening)|\h+(noon|midnight))(?![\p{L}\d:])""",RegexOption.IGNORE_CASE)
    private val russianWhole=Regex("""(?<![\p{L}\d:])(0?[1-9]|1[012]|${russianHours.keys.sorted().joinToString("|")})(?:\h+час(?:а|ов)?)?\h+(утра|дня|вечера|ночи)(?![\p{L}\d:])""",RegexOption.IGNORE_CASE)
    private val englishHalf=Regex("""\bhalf\h+past\h+([1-9]|1[012]|${englishHours.joinToString("|")})(?:\h*([ap])\.?m\.?|\h+in the\h+(morning|afternoon|evening))?(?=\h*(?:[.,!?;]|$))""",RegexOption.IGNORE_CASE)
    private val explicitMinutes=Regex("""(?<![\p{L}\d:])(0?[1-9]|1[0-2]):([0-5][0-9])(?:\h*([ap])\.?m\.?|\h+in\h+the\h+(morning|afternoon|evening)|\h+(утра|дня|вечера|ночи))(?![\p{L}\d:])""",RegexOption.IGNORE_CASE)
    private val clockTimes=Regex("""(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])""")

    private fun englishHalfText(text:String,requiresDaypart:Boolean=false,allowUnpunctuatedEnd:Boolean=true):String =
        englishHalf.replace(text) { m ->
            if(!allowUnpunctuatedEnd && text.substring(m.range.last+1).isBlank())return@replace m.value
            val w=m.groupValues[1].lowercase(Locale.ROOT)
            val hour=w.toIntOrNull() ?: (englishHours.indexOf(w)+1)
            val marker=m.groupValues[2].lowercase(Locale.ROOT)
            val part=m.groupValues[3].lowercase(Locale.ROOT)
            if(requiresDaypart && marker.isEmpty() && part.isEmpty())return@replace m.value
            val h=when {
                marker.isNotEmpty()->hour%12+if(marker=="p")12 else 0
                part.isNotEmpty()->{if(hour==12 && part!="afternoon")return@replace m.value;hour%12+if(part=="morning")0 else 12}
                else->hour
            }
            "$h:30"
        }

    fun review(text:String,lang:String,partner:String):String {
        if(!((lang=="en"&&partner=="ru")||(lang=="ru"&&partner=="en")))return text
        var result=if(lang=="ru")prepare(text,lang,partner) else englishHalfText(text)
        if(lang=="en") {
            result=englishWhole.replace(result){ m ->
                val w=m.groupValues[1].lowercase(Locale.ROOT)
                val hour=w.toIntOrNull() ?: (englishHours.indexOf(w)+1)
                val part=m.groupValues[3].lowercase(Locale.ROOT)
                val marker=m.groupValues[2].lowercase(Locale.ROOT)
                val h=when{
                    marker.isNotEmpty()->hour%12+if(marker=="p")12 else 0
                    part.isNotEmpty()->{if(hour==12 && part=="morning")return@replace m.value;hour%12+if(part=="morning")0 else 12}
                    hour==12 -> if(m.groupValues[4].equals("noon",true))12 else 0
                    else->return@replace m.value
                }
                "$h:00"
            }
        } else result=russianWhole.replace(result){m->
            val w=m.groupValues[1].lowercase(Locale.ROOT)
            val hour=w.toIntOrNull() ?: russianHours[w] ?: return@replace m.value
            val h=when(m.groupValues[2].lowercase(Locale.ROOT)){
                "утра"->{if(hour==12)return@replace m.value;hour}
                "дня","вечера"->hour%12+12
                "ночи"->{if(hour>5&&hour!=12)return@replace m.value;hour%12}
                else->return@replace m.value
            }
            "$h:00"
        }
        // Compare the same instant even when a translation keeps a 12-hour
        // clock and spells the daypart out. Never carry a marker across lines.
        return explicitMinutes.replace(result) { m ->
            val hour=m.groupValues[1].toInt()
            val period=m.groups[3] ?: m.groups[4] ?: m.groups[5] ?: return@replace m.value
            val h=when(period.value.lowercase(Locale.ROOT)) {
                "a" -> hour%12
                "p","afternoon","дня" -> hour%12+12
                "вечера","evening" -> if(hour<12)hour+12 else return@replace m.value
                "ночи" -> if(hour<=5 || hour==12)hour%12 else return@replace m.value
                else -> return@replace m.value // Morning already uses the same digits.
            }
            "$h:${m.groupValues[2]}"
        }
    }

    fun times(text:String):List<String> = clockTimes.findAll(text).map{
        "${it.groupValues[1].toInt()}:${it.groupValues[2]}"
    }.sorted().toList()
}
