package org.openoffline.translator.inference

/**
 * Russian speech text: ordinals written with a hyphenated ending ("16-е", "15-го", "2026-м")
 * are spelled out before synthesis when their grammatical form is known.
 * Ambiguous abbreviations are preserved unless adjacent words resolve them.
 * Uses the same base forms as OfflineCore/RussianSpeechText.swift.
 */
object RussianSpeechText {
    private enum class Form {
        MASCULINE, GENITIVE, DATIVE, PREPOSITIONAL, INSTRUMENTAL, NEUTER,
        FEMININE, FEMININE_ACCUSATIVE, FEMININE_OBLIQUE, PLURAL, PLURAL_GENITIVE, PLURAL_INSTRUMENTAL,
        AMBIGUOUS_Y, AMBIGUOUS_M, AMBIGUOUS_E
    }
    private val endings = mapOf(
        "ыми" to Form.PLURAL_INSTRUMENTAL, "ими" to Form.PLURAL_INSTRUMENTAL, "ми" to Form.PLURAL_INSTRUMENTAL,
        "ого" to Form.GENITIVE, "его" to Form.GENITIVE, "го" to Form.GENITIVE,
        "ому" to Form.DATIVE, "ему" to Form.DATIVE, "му" to Form.DATIVE,
        "ый" to Form.MASCULINE, "ий" to Form.MASCULINE, "ой" to Form.AMBIGUOUS_Y, "й" to Form.AMBIGUOUS_Y,
        "ым" to Form.INSTRUMENTAL, "им" to Form.INSTRUMENTAL, "ом" to Form.PREPOSITIONAL, "ем" to Form.PREPOSITIONAL, "м" to Form.AMBIGUOUS_M,
        "ое" to Form.NEUTER, "ее" to Form.NEUTER, "е" to Form.AMBIGUOUS_E,
        "ые" to Form.PLURAL, "ие" to Form.PLURAL, "и" to Form.PLURAL,
        "ая" to Form.FEMININE, "яя" to Form.FEMININE, "я" to Form.FEMININE,
        "ую" to Form.FEMININE_ACCUSATIVE, "юю" to Form.FEMININE_ACCUSATIVE, "ю" to Form.FEMININE_ACCUSATIVE,
        "ых" to Form.PLURAL_GENITIVE, "их" to Form.PLURAL_GENITIVE, "х" to Form.PLURAL_GENITIVE
    )
    private val stems = mapOf(
        1 to "перв", 2 to "втор", 3 to "трет", 4 to "четвёрт", 5 to "пят", 6 to "шест", 7 to "седьм", 8 to "восьм", 9 to "девят",
        10 to "десят", 11 to "одиннадцат", 12 to "двенадцат", 13 to "тринадцат", 14 to "четырнадцат", 15 to "пятнадцат",
        16 to "шестнадцат", 17 to "семнадцат", 18 to "восемнадцат", 19 to "девятнадцат", 20 to "двадцат", 30 to "тридцат",
        40 to "сороков", 50 to "пятидесят", 60 to "шестидесят", 70 to "семидесят", 80 to "восьмидесят", 90 to "девяност",
        100 to "сот", 200 to "двухсот", 300 to "трёхсот", 400 to "четырёхсот", 500 to "пятисот", 600 to "шестисот",
        700 to "семисот", 800 to "восьмисот", 900 to "девятисот"
    )
    private val stressed = setOf(2, 6, 7, 8, 40)
    // In mixed text a hyphen can also belong to a code (SKU-15-го), a date or a URL.
    private const val hyphens = "\u2010\u2011-"
    private val pattern = Regex(
        """(?<![\p{L}\p{M}\p{Nd}_.,/\\@=$hyphens])([0-9]{1,4})[$hyphens](""" +
            endings.keys.joinToString("|") + """)(?![\p{L}\p{M}\p{Nd}_/\\@=$hyphens])""",
        RegexOption.IGNORE_CASE
    )

    // Bounded vocabulary, identical to Apple: suffix-only guesses misclassify words such as "линии".
    private val masculineNouns = setOf(
        "этаж", "раз", "рейс", "класс", "день", "год", "номер", "пункт", "дом", "час",
        "поезд", "вагон", "путь", "вариант", "том", "вопрос", "приз", "квартал", "месяц"
    )
    private val feminineObliqueNouns = setOf(
        "улицы", "улице", "улицей", "остановки", "остановке", "остановкой",
        "станции", "станцией", "линии", "линией", "школы", "школе", "школой",
        "страницы", "странице", "страницей", "попытки", "попытке", "попыткой",
        "недели", "неделе", "неделей", "главы", "главе", "главой"
    )
    private val neuterNouns = setOf("число", "место", "окно", "здание", "задание", "упражнение")
    private val pluralNouns = setOf(
        "годы", "дни", "места", "числа", "этажи", "рейсы", "классы", "номера", "дома",
        "страницы", "улицы", "школы", "станции", "линии", "недели", "окна", "здания", "задания", "упражнения"
    )
    private val months = setOf(
        "января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа",
        "сентября", "октября", "ноября", "декабря"
    )

    fun expandOrdinals(text: String): String {
        if (text.none { it in '0'..'9' }) return text
        return pattern.replace(text) { match ->
            val after = match.range.last + 1
            // Preserve a filename or host label, but not a sentence-final period.
            if (text.getOrNull(after) == '.' && text.getOrNull(after + 1)?.isLetterOrDigit() == true)
                return@replace match.value
            val number = match.groupValues[1].toInt()
            val candidate = endings[match.groupValues[2].lowercase()] ?: return@replace match.value
            val form = resolve(candidate, number, text, match.range)
            if (form == null) match.value else ordinal(number, form) ?: match.value
        }
    }

    private fun Char.isGap() = this == '\t' || category == CharCategory.SPACE_SEPARATOR

    private fun resolve(form: Form, number: Int, text: String, range: IntRange): Form? {
        if (form != Form.AMBIGUOUS_Y && form != Form.AMBIGUOUS_M && form != Form.AMBIGUOUS_E) return form
        // Do not infer agreement across punctuation, intervening adjectives, or a newline.
        var start = range.last + 1
        while (start < text.length && text[start].isGap()) start++
        var end = start
        while (end < text.length && text[end].isLetter()) end++
        val nextWord = text.substring(start, end).lowercase()
        return when (form) {
            Form.AMBIGUOUS_Y -> when {
                nextWord in feminineObliqueNouns -> Form.FEMININE_OBLIQUE
                nextWord in masculineNouns -> Form.MASCULINE
                else -> null
            }
            Form.AMBIGUOUS_M -> {
                if (nextWord.isEmpty() || nextWord in setOf("и", "или", "а", "но")) return null
                var previousEnd = range.first
                while (previousEnd > 0 && text[previousEnd - 1].isGap()) previousEnd--
                var previousStart = previousEnd
                while (previousStart > 0 && text[previousStart - 1].isLetter()) previousStart--
                val preposition = text.substring(previousStart, previousEnd).lowercase()
                when (preposition) {
                    "в", "во", "на", "о", "об", "обо", "при" -> Form.PREPOSITIONAL
                    "перед", "пред", "над", "под", "за", "с", "со", "между" -> Form.INSTRUMENTAL
                    else -> null
                }
            }
            Form.AMBIGUOUS_E -> when {
                nextWord in pluralNouns -> Form.PLURAL
                nextWord in neuterNouns -> Form.NEUTER
                number !in 1..31 -> null
                nextWord in months -> Form.NEUTER
                // Conventional day-of-month reading of bare "16-е", including "17-е, а не 16-е".
                start == text.length || text[start] in ".,;:!?" -> Form.NEUTER
                else -> null
            }
            else -> form
        }
    }

    // Only whole thousands, hundreds and tens are prefixes. Reuse them across sentences.
    private val thousands = listOf("", "тысяча", "две тысячи", "три тысячи", "четыре тысячи",
        "пять тысяч", "шесть тысяч", "семь тысяч", "восемь тысяч", "девять тысяч")
    private val hundreds = listOf("", "сто", "двести", "триста", "четыреста", "пятьсот",
        "шестьсот", "семьсот", "восемьсот", "девятьсот")
    private val tens = listOf("", "", "двадцать", "тридцать", "сорок", "пятьдесят",
        "шестьдесят", "семьдесят", "восемьдесят", "девяносто")

    private fun ordinal(number: Int, form: Form): String? {
        if (number <= 0 || number >= 10_000) return null
        val rest = number % 100
        val last = when {
            rest == 0 -> number % 1000
            rest < 20 || rest % 10 == 0 -> rest
            else -> rest % 10
        }
        // Exact thousands need a compound stem, so leave those to the voice.
        val stem = stems[last] ?: return null
        return buildString {
            if (number >= 1000) append(thousands[number / 1000]).append(' ')
            if (rest != 0 && number % 1000 >= 100) append(hundreds[number / 100 % 10]).append(' ')
            if (rest > last) append(tens[rest / 10]).append(' ')
            append(stem)
            append(ending(form, soft = last == 3, stressed = last in stressed))
        }
    }

    private fun ending(form: Form, soft: Boolean, stressed: Boolean): String = if (soft) when (form) {
        Form.MASCULINE -> "ий"; Form.GENITIVE -> "ьего"; Form.DATIVE -> "ьему"; Form.PREPOSITIONAL -> "ьем"
        Form.INSTRUMENTAL -> "ьим"; Form.NEUTER -> "ье"; Form.FEMININE -> "ья"; Form.FEMININE_ACCUSATIVE -> "ью"
        Form.FEMININE_OBLIQUE -> "ьей"; Form.PLURAL -> "ьи"; Form.PLURAL_GENITIVE -> "ьих"; Form.PLURAL_INSTRUMENTAL -> "ьими"
        else -> error("Unresolved ordinal form")
    } else when (form) {
        Form.MASCULINE -> if (stressed) "ой" else "ый"; Form.GENITIVE -> "ого"; Form.DATIVE -> "ому"; Form.PREPOSITIONAL -> "ом"
        Form.INSTRUMENTAL -> "ым"; Form.NEUTER -> "ое"; Form.FEMININE -> "ая"; Form.FEMININE_ACCUSATIVE -> "ую"
        Form.FEMININE_OBLIQUE -> "ой"; Form.PLURAL -> "ые"; Form.PLURAL_GENITIVE -> "ых"; Form.PLURAL_INSTRUMENTAL -> "ыми"
        else -> error("Unresolved ordinal form")
    }
}
