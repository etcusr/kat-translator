package org.openoffline.translator.android.updates

/**
 * Foreground-only cadence; persisted wall time supports old preferences/reboot. Within the same
 * boot elapsed realtime is authoritative, so wall-clock corrections cannot cause repeat checks
 * or repeat offers. A backwards wall clock after reboot conservatively waits rather than nags.
 */
internal data class UpdateClockMark(val wallMs: Long, val elapsedMs: Long, val bootCount: Int)
internal data class UpdateOfferMark(val versionCode: Long, val time: UpdateClockMark)

internal object UpdateCadence {
    const val DAY_MS = 24 * 60 * 60 * 1000L
    const val OFFER_MS = 7 * DAY_MS

    fun automaticEnabled(explicit: Boolean?): Boolean = explicit ?: true

    private fun elapsed(now: UpdateClockMark, previous: UpdateClockMark, delay: Long): Boolean {
        if (now.bootCount >= 0 && now.bootCount == previous.bootCount &&
            now.elapsedMs >= 0 && previous.elapsedMs >= 0 && now.elapsedMs >= previous.elapsedMs)
            return now.elapsedMs - previous.elapsedMs >= delay
        return now.wallMs >= 0 && previous.wallMs >= 0 && now.wallMs >= previous.wallMs &&
            now.wallMs - previous.wallMs >= delay
    }

    /** A manual check is never blocked by preference/cooldown; other in-flight safety gates still apply. */
    fun mayCheck(manual: Boolean, automatic: Boolean, now: UpdateClockMark, previous: UpdateClockMark?): Boolean =
        manual || (automatic && (previous == null || elapsed(now, previous, DAY_MS)))

    /**
     * Offer greater codes immediately on the next successful daily check. Never resurface an older
     * known code if a feed is replayed, and never offer an already installed version.
     */
    fun mayOffer(versionCode: Long, installedCode: Long, now: UpdateClockMark, previous: UpdateOfferMark?): Boolean =
        versionCode > installedCode && when {
            previous == null -> true
            versionCode > previous.versionCode -> true
            versionCode < previous.versionCode -> false
            else -> elapsed(now, previous.time, OFFER_MS)
        }

    /** Do not shorten persisted wall cooldown after a backwards clock correction. */
    fun rememberTime(now: UpdateClockMark, previous: UpdateClockMark?): UpdateClockMark =
        now.copy(wallMs = maxOf(now.wallMs, previous?.wallMs ?: now.wallMs))

    fun rememberOffer(versionCode: Long, now: UpdateClockMark, previous: UpdateOfferMark?): UpdateOfferMark =
        if (previous != null && previous.versionCode > versionCode) previous
        else UpdateOfferMark(versionCode, rememberTime(now, previous?.time))
}
