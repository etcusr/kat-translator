package org.openoffline.translator.android

import java.text.Normalizer
import java.util.Locale

/** Source-side travel vocabulary for the compact RU/VI model. Never edit the user's transcript. */
internal object VoxTravel {
    fun supports(from: String, to: String) = (from == "ru" && to == "vi") || (from == "vi" && to == "ru")

    private fun term(pattern: String) = Regex("(?<![\\p{L}\\p{N}])(?:$pattern)(?![\\p{L}\\p{N}])", RegexOption.IGNORE_CASE)
    private fun glossary(vararg entries: Pair<String, String>) = entries.map { (key, value) -> term(key) to value }
    private fun apply(text: String, rules: List<Pair<Regex, String>>) =
        rules.fold(text) { s, (key, value) -> key.replace(s, value) }

    private val ru = glossary(
        "полкило(?:грамма)?" to "500 граммов",
        "два нижних места(?= в (?:одном )?купе)" to "две нижние спальные полки",
        "обратный билет" to "билет только на обратный путь",
        "без пересадок" to "напрямую",
        "оставить у вас (чемоданы|сумки)" to "оставить у вас наши $1"
    )
    private val vi = glossary(
        "nửa (?:ký|kí|kg|ki-lô-gam)" to "500 gam",
        "biển số đuôi(?= [0-9]{2}(?![0-9]))" to "hai số cuối của biển số là",
        "đổi chiều về" to "đổi vé cho chuyến về",
        "hủy sát giờ" to "hủy vào phút cuối",
        "cấm dừng" to "không được phép dừng xe",
        "để em tấp vào lề" to "tôi sẽ dừng xe bên lề đường",
        "phí cầu đường" to "phí sử dụng đường bộ",
        "phở bò tái" to "phở với thịt bò chưa chín hẳn",
        "bò chín" to "thịt bò đã nấu chín",
        "em đang đỗ(?! xe)" to "tôi đang đỗ xe",
        "em cân hơi lố" to "tôi đã cân dư",
        "em còn thiếu (anh|chị)" to "tôi vẫn còn nợ $1"
    )
    private val changeBus = term("пересесть(?! (?:в (?:этом |том )?автобусе|к окну|на (?:другое )?место|поближе|назад|впер[её]д))")
    private val busRu = term("автобус(?:а|е|ом|ы|ов)?")
    private val busVi = term("xe buýt")
    private val terminus = term("bến cuối")
    private val transit = term("автобус[ае]?|такси|рейс|поезд[ае]?|билет[аы]?|вокзал[ае]?|аэропорт[ау]?")
    private val cities = glossary(
        "Хой[ -]?ан(?:а|е|у|ом)?" to "Hội An", "Хюэ" to "Huế",
        "Дананг(?:а|е|у|ом)?" to "Đà Nẵng", "Нячанг(?:а|е|у|ом)?" to "Nha Trang",
        "Хошимин(?:а|е|у|ом)?" to "Hồ Chí Minh", "Фукуок(?:а|е|у|ом)?" to "Phú Quốc"
    )
    private val directions = term("anh xuống|chị xuống|anh chị xuống")
    private val food = term("порци(?:ю|я|и|й)|говядиной|курицей|лапшой|закажу|заказать")
    private val pho = term("фо")
    private val phoSpeech = term("фос(?= (?:говядиной|курицей|лапшой))")
    private val hotel = term("trả phòng|nhận phòng|khách sạn|lễ tân")
    private val miniBar = term("mini bao")
    private val gigabytes = term("(\\d+|một|hai|ba|bốn|năm|sáu|bảy|tám|chín|mười) (?:ghi|vi) ga (?:bai|bay)")
    private val sim = term("tốc độ|mạng|dữ liệu|sim")
    private val gigabyteLimit = term("(\\d+|один|два|три|четыре|пять|десять) гигабайт(?:а|ов)?")
    private val price = term("цен[ауые]|стоит|стоимость|купить|торг|футбол\\p{L}+|возьму")
    private val weigh = term("взвести")
    private val mass = term("граммов|грамм|кг|полкило|килограмм(?:а|ы|ов)?")
    private val sell = term("отдадите(?= [^.!?\\n]{0,40}?\\bза (?:\\d|сто|двести|триста|четыреста|пятьсот|тысячу))")
    private val refund = term("залог|сдачу|паспорт|долг|депозит|деньги")
    private val punctuationBreak = Regex("(?<=[.!?…])\\s+|\\n+")
    private val ruOpen = Regex("^(?:можно (?:ли |у |мне |нам |поменять|перенести|оставить|оплатить|купить|заказать|взять)|(?:во )?сколько |где |когда |как (?:доехать|добраться|пройти)|который час|какой |какая |какие |есть ли |нуж(?:ен|на|но) ли |вы на какой |это .+ или )",RegexOption.IGNORE_CASE)
    private val secondQuestion = Regex("""(?iu)^(сколько .{4,80}?)\s+((?:платная дорога|завтрак|налог|багаж|трансфер|страховка|сбор) (?:уже )?(?:входит|включ[её]н)\b.*)$""")
    private val ruTail = term("сколько (?:стоит|вы|надо|будет)|можно (?:ли|уже|поменять|перенести|оплатить)|вы можете|вы на какой|успеете|вы верн[её]те|отдадите|это на каждый")
    private val viEnd = term("(?:được không(?: anh| chị| ạ)?|hay không|không ạ|không à|bao nhiêu|mấy giờ)")
    private val ruConditional = term("если|когда|хочу знать|спросил[аи]?|скажите|знаю|уточнить|насколько")
    private val alternative = term("или")
    private val ruEither = term("залог|доплата|автобус|пересесть|за штуку|за килограмм|гигабайт(?:а|ов)?")
    private val viChoice = term("hay")
    private val viQuestion = term("muốn|chọn|ăn|uống|lấy")
    private val wordCount = Regex("\\s+")
    private fun question(piece: String, language: String): String {
        if (piece.length !in 3..260 || piece.last() in "!?…:" || piece.contains("://")) return piece
        val body = piece.removeSuffix(".")
        val lower = body.lowercase(Locale.ROOT)
        if (language == "vi") {
            val end = viEnd.findAll(body).lastOrNull()
            if (end?.range?.last == body.lastIndex || (viChoice.containsMatchIn(body) && viQuestion.containsMatchIn(lower.substringBefore(" hay ")) && lower.startsWith("anh "))) return "$body?"
            return piece
        }
        // Only high confidence cues in a short utterance. Don't turn reported speech into a question.
        if (lower.startsWith("я знаю") || lower.startsWith("я не знаю") || lower.startsWith("он сказал")) return piece
        secondQuestion.matchEntire(body)?.let { match ->
            return match.groupValues[1]+"? "+match.groupValues[2].replaceFirstChar { it.uppercase() }+"?"
        }
        val tail = ruTail.findAll(body).lastOrNull()
        val asks = ruOpen.containsMatchIn(body) ||
            (alternative.containsMatchIn(body) && ruEither.containsMatchIn(body)) ||
            (tail != null && (lower.startsWith("если ") || tail.value.startsWith("сколько", true)))
        if (tail != null && tail.range.first > 0) {
            val prefix = body.substring(0,tail.range.first).trimEnd(' ', ',')
            val suffix = body.substring(tail.range.first)
            if (lower.startsWith("если ") && !prefix.contains(',')) return "$prefix, $suffix?"
            if (!ruConditional.containsMatchIn(prefix) && wordCount.findAll(prefix).count() >= 2 &&
                !prefix.endsWith("что",true) && !prefix.endsWith("и",true)) {
                val stop = if (ruOpen.containsMatchIn(prefix)) "?" else "."
                return "$prefix$stop " + suffix.replaceFirstChar { it.uppercase() } + "?"
            }
        }
        return if (asks) "$body?" else piece
    }

    private fun restoreQuestions(text: String, lang: String): String {
        var offset = 0
        return buildString {
            for (separator in punctuationBreak.findAll(text)) {
                append(question(text.substring(offset,separator.range.first),lang))
                append(separator.value)
                offset = separator.range.last+1
            }
            append(question(text.substring(offset),lang))
        }
    }

    private val afterNoon = Regex("""(?iu)\btrước (1|2|3|4|5|6|một|hai|ba|bốn|năm|sáu) giờ chiều\b((?:[^.!?\n]|\.(?=\d)){1,90}?)\bsau \1 giờ\b(?! (?:sáng|tối|chiều|trưa|nữa))""")
    private val ruHour = listOf("час","два","три","четыре","пять","шесть","семь","восемь","девять","десять","одиннадцать","двенадцать")
    private val quarter = term("без четверти (\\d{1,2}|${ruHour.joinToString("|")}) (утра|вечера|ночи|дня)")
    private fun russianQuarter(m: MatchResult):String {
        val n=m.groupValues[1].lowercase(Locale.ROOT)
        val period=m.groupValues[2].lowercase(Locale.ROOT)
        var h=n.toIntOrNull() ?: (ruHour.indexOf(n)+1)
        if(h !in 1..12) return m.value
        if(period=="вечера" || period=="дня") {
            if(h<12) h+=12
        }
        if(period=="ночи" && h==12) h=0
        return String.format(Locale.ROOT,"%02d:45",(h+23)%24)
    }
    private val clock = term("(\\d{1,2}|một|hai|ba|bốn|năm|sáu|bảy|tám|chín|mười(?: (?:một|hai))?) giờ(?: (kém) (\\d{1,2}|mười(?: (?:một|hai|ba|bốn|lăm|sáu|bảy|tám|chín))?|hai mươi|năm)| (rưỡi))?(?: (sáng|chiều|tối|trưa))?")
    private val weight = term("(\\d{1,3}|một|hai|ba|bốn|năm|sáu|bảy|tám|chín|mười) lạng")
    private val viDigit = listOf("không","một","hai","ba","bốn","năm","sáu","bảy","tám","chín","mười")
    private val digitWord = viDigit.take(10).joinToString("|")
    private val plateDigits = term("biển số đuôi ($digitWord) ($digitWord)(?! (?:$digitWord))")
    private val routeNo = term("(xe buýt số|cột số|cổng số|phòng số) ($digitWord)(?! (?:$digitWord|trăm|mươi))")
    // Avoid rewriting only the last word or digit of a larger quantity.
    private val compoundPrefix = Regex("""(?iu)(?:\b(?:mươi|mười|trăm|phẩy)\s+|\d[.,])$""")
    private fun partialNumber(text: String, m: MatchResult): Boolean {
        val i = m.range.first
        return compoundPrefix.containsMatchIn(text.substring(maxOf(0, i - 16), i))
    }
    private val serviceAddress = term("(đón|chở|đưa) anh chị")

    private fun viNumber(s: String): Int? {
        s.toIntOrNull()?.let { return it }
        if (s == "hai mươi") return 20
        if (s.startsWith("mười ")) return viNumber(s.substringAfter(' '))?.plus(10)
        return if (s=="lăm") 5 else viDigit.indexOf(s).takeIf { it>=0 }
    }
    private fun vietnameseTime(m: MatchResult): String {
        val (h,minus,minute,half,period) = m.groupValues.drop(1).map { it.lowercase(Locale.ROOT) }
        var hour = viNumber(h) ?: return m.value
        if (hour !in 1..23 || (period.isEmpty() && minus.isEmpty())) return m.value
        if (hour==12 && period=="sáng") return m.value
        if (period.isEmpty() && hour<=12 && minus.isNotEmpty()) return m.value
        if ((hour in 1..11 && period in setOf("chiều","tối")) || (hour in 1..2 && period=="trưa")) hour+=12
        val minutes = when {
            minus.isNotEmpty() -> {
                val n = viNumber(minute)?.takeIf { it in 1..59 } ?: return m.value
                hour--; 60-n
            }
            half.isNotEmpty() -> 30
            else -> 0
        }
        val suffix = if (period.isEmpty() || (period=="chiều" && hour>12)) "" else " $period"
        return String.format(Locale.ROOT,"%02d:%02d%s",hour,minutes,suffix)
    }

    fun prepare(input: String, from: String, to: String, speech: Boolean): String {
        if (!supports(from,to) || input.length>4096 || input.contains("://") || input.contains('\u0000')) return input
        val source = Normalizer.normalize(input,Normalizer.Form.NFC)
        var s = if (speech) restoreQuestions(source,from) else source
        if (from=="ru") {
            s=quarter.replace(s,::russianQuarter)
            if (transit.containsMatchIn(s)) s=apply(s,cities)
            if (busRu.containsMatchIn(s)) s=changeBus.replace(s,"сменить автобус")
            if (speech && mass.containsMatchIn(s) && price.containsMatchIn(s)) s=weigh.replace(s,"взвесьте")
            if (price.containsMatchIn(s) && !refund.containsMatchIn(s)) s=sell.replace(s,"продадите")
            if (food.containsMatchIn(s)) {
                if (speech) s=phoSpeech.replace(s,"фо с")
                if (!s.contains("суп фо",true)) s=pho.replace(s,"суп phở")
            }
            if (s.contains("на каждый",true)) s=gigabyteLimit.replace(s,"лимит $1 ГБ")
            s = apply(s,ru)
        } else {
            if (speech) {
                s=plateDigits.replace(s) { m ->
                    "biển số đuôi "+viNumber(m.groupValues[1].lowercase(Locale.ROOT))+viNumber(m.groupValues[2].lowercase(Locale.ROOT))
                }
                s=routeNo.replace(s) { m -> m.groupValues[1]+" "+viNumber(m.groupValues[2].lowercase(Locale.ROOT)) }
            }
            s=serviceAddress.replace(s,"$1 bạn")
            if (busVi.containsMatchIn(s)) {
                if (terminus.containsMatchIn(s)) s=directions.replace(s,"bạn hãy xuống")
                s=terminus.replace(s,"trạm xe buýt cuối cùng")
            }
            if (speech && hotel.containsMatchIn(s)) s=miniBar.replace(s,"minibar")
            if (sim.containsMatchIn(s)) s=gigabytes.replace(s) { m ->
                val n=m.groupValues[1]
                (viNumber(n.lowercase(Locale.ROOT))?.toString() ?: n)+" GB"
            }
            s=afterNoon.replace(s) { m -> m.value+" chiều" }
            s=clock.replace(s) { m -> if (partialNumber(s,m)) m.value else vietnameseTime(m) }
            s=weight.replace(s) { m ->
                if (partialNumber(s,m)) m.value
                else viNumber(m.groupValues[1].lowercase(Locale.ROOT))?.let { "${it*100} gam" } ?: m.value
            }
            s=apply(s,vi)
        }
        return VoxAmounts.spellings(s,from)
    }
}
