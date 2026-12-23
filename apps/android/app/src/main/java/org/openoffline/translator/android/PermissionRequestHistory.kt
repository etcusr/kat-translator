package org.openoffline.translator.android

/**
 * Android's rationale flag is false before the first request, after a revoked
 * grant, and when requests are blocked. Only a recent denial history makes
 * the last case a reason to route an explicit tap to system settings.
 */
internal object PermissionRequestHistory {
    fun restored(granted: Boolean, wasAsked: Boolean, storedDenials: Int?): Int =
        if (granted) 0 else (storedDenials ?: if (wasAsked) 1 else 0).coerceIn(0, 2)

    fun afterResult(previous: Int, granted: Boolean): Int =
        if (granted) 0 else (previous.coerceIn(0, 2) + 1).coerceAtMost(2)

    fun needsSettings(granted: Boolean, denials: Int, rationale: Boolean?): Boolean =
        !granted && denials >= 2 && rationale == false
}
