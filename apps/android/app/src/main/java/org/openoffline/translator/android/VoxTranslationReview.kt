package org.openoffline.translator.android

/** Run the same final checks before speech in the app and before insertion from the keyboard. */
internal class VoxTranslationReview(private val original: String, from: String, private val to: String) {
    val travel = VoxTravel.supports(from, to)
    private val currencies = VoxCurrencyAssociation.needsCheck(original)
    private val numeric = VoxNumericReview.expected(original, from, to)
    val needsFinalText get() = travel || currencies || numeric != null

    data class Result(val text: String, val checkAmounts: Boolean)

    fun finish(request: String, raw: String): Result {
        val translated = if (travel) VoxAmounts.restoreDong(request, raw, to) else raw
        val check = (travel && VoxAmounts.mismatch(request, translated)) ||
            (currencies && VoxCurrencyAssociation.mismatch(original, translated)) ||
            numeric?.mismatch(translated) == true
        return Result(translated, check)
    }
}
