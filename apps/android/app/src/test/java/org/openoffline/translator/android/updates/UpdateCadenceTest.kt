package org.openoffline.translator.android.updates

import org.junit.Assert.*
import org.junit.Test

class UpdateCadenceTest {
    private val day = UpdateCadence.DAY_MS
    private val week = UpdateCadence.OFFER_MS
    private val start = UpdateClockMark(1_000_000_000L, 10_000L, 7)
    private fun at(delta: Long, wallDelta: Long = delta) =
        UpdateClockMark(start.wallMs + wallDelta, start.elapsedMs + delta, start.bootCount)

    @Test fun freshDefaultAndExplicitOptOut() {
        assertTrue(UpdateCadence.automaticEnabled(null))
        assertTrue(UpdateCadence.automaticEnabled(true))
        assertFalse(UpdateCadence.automaticEnabled(false))
        assertTrue(UpdateCadence.mayCheck(false, true, start, null))
        assertFalse(UpdateCadence.mayCheck(false, false, start, null))
        // Manual checking is always available, even after opt-out or within daily cooldown.
        assertTrue(UpdateCadence.mayCheck(true, false, start, start))
        assertTrue(UpdateCadence.mayCheck(true, true, start, start))
    }

    @Test fun dailyChecksIgnoreWallClockJumpsWithinSameBoot() {
        assertFalse(UpdateCadence.mayCheck(false, true, at(day - 1), start))
        assertTrue(UpdateCadence.mayCheck(false, true, at(day), start))
        assertFalse(UpdateCadence.mayCheck(false, true, at(1_000L, 100 * day), start))
        assertTrue(UpdateCadence.mayCheck(false, true, at(day, -day), start))
    }

    @Test fun persistedDailyCheckRebootAndLegacyFallback() {
        val persisted = start.copy()
        val rebootBefore = UpdateClockMark(start.wallMs + day - 1, 200, 8)
        val rebootAfter = rebootBefore.copy(wallMs = start.wallMs + day)
        assertFalse(UpdateCadence.mayCheck(false, true, rebootBefore, persisted))
        assertTrue(UpdateCadence.mayCheck(false, true, rebootAfter, persisted))
        assertFalse(UpdateCadence.mayCheck(false, true, rebootBefore.copy(wallMs = start.wallMs - day), persisted))
        val legacy = start.copy(elapsedMs = -1, bootCount = -1)
        assertFalse(UpdateCadence.mayCheck(false, true, at(day - 1), legacy))
        assertTrue(UpdateCadence.mayCheck(false, true, at(day), legacy))
    }

    @Test fun sameVersionIsQuietForSevenDaysButHigherVersionIsImmediate() {
        assertTrue(UpdateCadence.mayOffer(32, 31, start, null))
        val offered = UpdateCadence.rememberOffer(32, start, null)
        assertFalse(UpdateCadence.mayOffer(32, 31, at(week - 1), offered))
        assertTrue(UpdateCadence.mayOffer(32, 31, at(week), offered))
        assertTrue(UpdateCadence.mayOffer(33, 31, at(1), offered))
        // Replay of an older known release and an already-installed version never produces an offer.
        assertFalse(UpdateCadence.mayOffer(31, 30, at(week), offered))
        assertFalse(UpdateCadence.mayOffer(32, 32, at(week), offered))
        assertFalse(UpdateCadence.mayOffer(32, 33, at(week), offered))
    }

    @Test fun dismissalRestartsSameVersionCooldownAndNeverLowersHighestCode() {
        val offered = UpdateCadence.rememberOffer(32, start, null)
        val dismissed = UpdateCadence.rememberOffer(32, at(2 * day), offered)
        assertFalse(UpdateCadence.mayOffer(32, 31, at(8 * day), dismissed))
        assertTrue(UpdateCadence.mayOffer(32, 31, at(9 * day), dismissed))
        assertTrue(UpdateCadence.mayOffer(33, 31, at(3 * day), dismissed))
        assertEquals(dismissed, UpdateCadence.rememberOffer(31, at(3 * day), dismissed))
    }

    @Test fun offerCooldownSurvivesRestartClockCorrectionAndUpgrade() {
        val stored = UpdateCadence.rememberOffer(32, start, null).copy()
        assertFalse(UpdateCadence.mayOffer(32, 31, at(1_000L, 100 * day), stored))
        assertTrue(UpdateCadence.mayOffer(32, 31, at(week, -day), stored))
        val rebootBackwards = UpdateClockMark(start.wallMs - day, 100, 8)
        assertFalse(UpdateCadence.mayOffer(32, 31, rebootBackwards, stored))
        assertTrue(UpdateCadence.mayOffer(33, 32, rebootBackwards, stored))
        // A backwards correction must not shorten the wall fallback when the device next reboots.
        val dismissed = UpdateCadence.rememberOffer(32, at(day, -day), stored)
        assertEquals(start.wallMs, dismissed.time.wallMs)
        assertFalse(UpdateCadence.mayOffer(32, 31, UpdateClockMark(start.wallMs + week - 1, 0, 9), dismissed))
        assertTrue(UpdateCadence.mayOffer(32, 31, UpdateClockMark(start.wallMs + week, 0, 9), dismissed))
    }
}
