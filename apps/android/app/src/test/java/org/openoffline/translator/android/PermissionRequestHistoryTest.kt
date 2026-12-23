package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class PermissionRequestHistoryTest {
    @Test fun expiredGrantAndFirstDismissalUseNativeRequest() {
        assertEquals(0, PermissionRequestHistory.restored(true, true, 2))
        val granted = PermissionRequestHistory.afterResult(2, true)
        assertFalse(PermissionRequestHistory.needsSettings(false, granted, false))
        assertEquals(0, PermissionRequestHistory.restored(false, true, granted))
        assertFalse(PermissionRequestHistory.needsSettings(false, 0, false))
        assertFalse(PermissionRequestHistory.needsSettings(false, 1, false))
        assertFalse(PermissionRequestHistory.needsSettings(false, 1, true))
    }
    @Test fun repeatedDenialOnlyRequiresSettingsWhenRationaleUnavailable() {
        val first = PermissionRequestHistory.afterResult(0, false)
        val second = PermissionRequestHistory.afterResult(first, false)
        assertEquals(2, second)
        assertTrue(PermissionRequestHistory.needsSettings(false, second, false))
        assertFalse(PermissionRequestHistory.needsSettings(false, second, true))
        assertFalse(PermissionRequestHistory.needsSettings(false, second, null))
        assertFalse(PermissionRequestHistory.needsSettings(true, second, false))
        assertEquals(2, PermissionRequestHistory.afterResult(99, false))
        assertEquals(0, PermissionRequestHistory.afterResult(2, true))
    }
    @Test fun oldAskedFlagDoesNotPreventNativeRequestOnUpgrade() {
        assertEquals(0, PermissionRequestHistory.restored(false, false, null))
        assertEquals(1, PermissionRequestHistory.restored(false, true, null))
        assertFalse(PermissionRequestHistory.needsSettings(false, PermissionRequestHistory.restored(false, true, null), false))
        assertEquals(0, PermissionRequestHistory.restored(true, true, null))
    }
}
