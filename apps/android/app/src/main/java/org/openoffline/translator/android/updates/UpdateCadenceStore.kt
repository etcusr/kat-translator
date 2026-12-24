package org.openoffline.translator.android.updates

import android.content.SharedPreferences

/** Updater-owned preference keys. Existing explicit opt-out and legacy daily wall stamp are retained. */
internal class UpdateCadenceStore(private val preferences: SharedPreferences) {
    companion object {
        private const val AUTO = "automatic"
        private const val LAST = "lastCheck"
        private const val OFFER_CODE = "offerCode"
        private const val OFFER_TIME = "offerTime"
    }

    val automatic: Boolean get() = UpdateCadence.automaticEnabled(
        if (preferences.contains(AUTO)) preferences.getBoolean(AUTO, true) else null
    )

    fun changeAutomatic(value: Boolean) { preferences.edit().putBoolean(AUTO, value).apply() }

    // LAST keeps the legacy wall-time key. Missing monotonic keys conservatively fall back to wall time.
    private fun readTime(key: String): UpdateClockMark? =
        if (!preferences.contains(key)) null else UpdateClockMark(
            preferences.getLong(key, 0), preferences.getLong("$key.elapsed", -1), preferences.getInt("$key.boot", -1))

    private fun saveTime(editor: SharedPreferences.Editor, key: String, mark: UpdateClockMark): SharedPreferences.Editor =
        editor.putLong(key, mark.wallMs).putLong("$key.elapsed", mark.elapsedMs).putInt("$key.boot", mark.bootCount)

    fun lastCheck(): UpdateClockMark? = readTime(LAST)

    fun rememberCheck(now: UpdateClockMark) {
        saveTime(preferences.edit(), LAST, UpdateCadence.rememberTime(now, lastCheck())).apply()
    }

    fun lastOffer(): UpdateOfferMark? {
        val code = preferences.getLong(OFFER_CODE, -1)
        val time = readTime(OFFER_TIME) ?: return null
        return if (code > 0) UpdateOfferMark(code, time) else null
    }

    fun rememberOffer(code: Long, now: UpdateClockMark) {
        val mark = UpdateCadence.rememberOffer(code, now, lastOffer())
        saveTime(preferences.edit().putLong(OFFER_CODE, mark.versionCode), OFFER_TIME, mark.time).apply()
    }
}
