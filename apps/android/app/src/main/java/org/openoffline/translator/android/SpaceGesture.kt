package org.openoffline.translator.android

import kotlin.math.abs

/** Measure displacement from ACTION_DOWN in pixels, including movement before release. */
internal class SpaceGesture(private val slop: Float, private val threshold: Float) {
    enum class Result { SPACE, SWITCH, IGNORE }
    private var moved = false
    private var cancelled = false

    fun move(dx: Float, dy: Float) {
        if (abs(dx) > slop || abs(dy) > slop) moved = true
        if (abs(dy) >= threshold && abs(dy) >= abs(dx)) cancelled = true
    }

    fun cancel() { cancelled = true }

    fun finish(dx: Float, dy: Float): Result {
        move(dx, dy)
        return when {
            cancelled -> Result.IGNORE
            abs(dx) >= threshold && abs(dx) >= abs(dy) * 1.6f -> Result.SWITCH
            !moved -> Result.SPACE
            else -> Result.IGNORE
        }
    }
}
