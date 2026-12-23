package org.openoffline.translator.android

/** Preserve one unambiguous grouped three-place decimal in complete Vox RU->EN inputs.
 * UI, history, and review retain the original. */
internal object VoxDecimalInput {
    private val grouped = Regex("""(?i)(?<![\p{L}\p{N}.,:/+\-])([+-]?[1-9][0-9]{0,2}(?:[ \u00A0\u202F][0-9]{3})+,[0-9]{3})(?=[ \u00A0\u202F]+(?:кг|км|л|м|EUR)(?![\p{L}\p{N}/]))""", RegexOption.IGNORE_CASE)
    private val identifierCue = Regex("""(?i)(?:[#№]|\b(?:номер|код|артикул)\h*[:#№]?)\h*$""", RegexOption.IGNORE_CASE)
    private val otherDigit = Regex("[0-9]")
    fun prepare(text:String, source:String, target:String, completeInput:Boolean=true):String {
        if(!completeInput || source!="ru" || target!="en" || ',' !in text) return text
        val match=grouped.findAll(text).singleOrNull() ?: return text
        val prefix=text.substring(0,match.range.first)
        val suffix=text.substring(match.range.last+1)
        if(otherDigit.containsMatchIn(prefix) || otherDigit.containsMatchIn(suffix) ||
            identifierCue.containsMatchIn(prefix))return text
        val amount=match.value.filter { it!=' ' && it!='\u00A0' && it!='\u202F' }
        return text.replaceRange(match.range,amount)
    }
}
