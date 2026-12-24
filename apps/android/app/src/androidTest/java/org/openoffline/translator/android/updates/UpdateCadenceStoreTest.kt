package org.openoffline.translator.android.updates

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class UpdateCadenceStoreTest {
    @Test fun persistedPreferenceAndOfferAreRetainedAcrossStoreRecreationAndUpgrade() {
        val inst = InstrumentationRegistry.getInstrumentation()
        assumeTrue(android.os.Build.HARDWARE == "ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticAppUpdate") == "1")
        val context = inst.targetContext
        val name = "kat.update.cadence.fixture"
        val prefs = context.getSharedPreferences(name, Context.MODE_PRIVATE)
        val day = UpdateCadence.DAY_MS
        val now = UpdateClockMark(1_000_000_000, 10_000, 7)
        try {
            assertTrue(prefs.edit().clear().commit())
            val first = UpdateCadenceStore(prefs)
            assertTrue(first.automatic)
            first.changeAutomatic(false)
            // Existing explicit off must not be overwritten by the new default.
            assertFalse(UpdateCadenceStore(prefs).automatic)
            assertTrue(UpdateCadence.mayCheck(true, first.automatic, now, first.lastCheck()))
            assertFalse(UpdateCadence.mayCheck(false, first.automatic, now, first.lastCheck()))
            // Legacy wall stamp remains readable after an app upgrade.
            assertTrue(prefs.edit().putLong("lastCheck", now.wallMs).commit())
            assertEquals(UpdateClockMark(now.wallMs, -1, -1), UpdateCadenceStore(prefs).lastCheck())
            first.rememberCheck(now)
            first.rememberOffer(32, now)
            val later = now.copy(wallMs = now.wallMs + day, elapsedMs = now.elapsedMs + day)
            first.rememberOffer(32, later) // dismissal
            val reopened = UpdateCadenceStore(context.getSharedPreferences(name, Context.MODE_PRIVATE))
            assertEquals(now, reopened.lastCheck())
            assertEquals(UpdateOfferMark(32, later), reopened.lastOffer())
            val sevenDaysAfterFirst = now.copy(wallMs = now.wallMs + 7 * day, elapsedMs = now.elapsedMs + 7 * day)
            assertFalse(UpdateCadence.mayOffer(32, 31, sevenDaysAfterFirst, reopened.lastOffer()))
            assertTrue(UpdateCadence.mayOffer(33, 32, later, reopened.lastOffer()))
            assertFalse(UpdateCadence.mayOffer(32, 32, later, reopened.lastOffer()))
            reopened.changeAutomatic(true)
            assertTrue(UpdateCadenceStore(prefs).automatic)
        } finally {
            prefs.edit().clear().commit()
            context.deleteSharedPreferences(name)
        }
    }
}
