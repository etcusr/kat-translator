package org.openoffline.translator.android

import kotlin.math.log10

/** The recorder already measures RMS. Keep only the last 2.5 seconds of display levels. */
internal data class MicrophoneActivity private constructor(
    val levels: List<Float>,
    val speechDetected: Boolean,
) {
    companion object {
        const val BAR_COUNT = 25
        val quiet = MicrophoneActivity(List(BAR_COUNT) { 0f }, false)

        // Same -60 … -12 dBFS display scale as OfflineCore/MicrophoneActivity.swift.
        fun normalized(rms: Float): Float {
            if (!rms.isFinite() || rms <= 0.001f) return 0f
            return ((20f * log10(rms) + 60f) / 48f).coerceIn(0f, 1f)
        }
    }

    /** Called by the existing 100 ms recording timer. Never changes VAD or recorded samples. */
    fun sample(rms: Float, speech: Boolean, ageMillis: Long): MicrophoneActivity {
        if (ageMillis >= 350) return quiet
        val level = normalized(rms)
        if (level == 0f && !speech) return quiet
        return MicrophoneActivity(levels.drop(1) + level, speech)
    }
}
