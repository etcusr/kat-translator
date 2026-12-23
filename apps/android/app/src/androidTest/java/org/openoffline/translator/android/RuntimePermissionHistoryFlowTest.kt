package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.view.KeyEvent
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test

/** Two independent invocations on a disposable emulator; no microphone capture. */
class RuntimePermissionHistoryFlowTest {
    @get:Rule val ui = createComposeRule()
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val permission = Manifest.permission.RECORD_AUDIO
    private val prefs get() = context.getSharedPreferences("kat-permissions", 0)
    private var starts = 0

    private fun isolated() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE == "ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticPermissionHistory") == "1")
    }
    private fun mount() {
        ui.setContent {
            val gate = rememberRuntimePermission(permission) { starts++ }
            Button(onClick = gate.allow, modifier = Modifier.testTag("allow")) {
                Text(if(gate.granted) "Granted" else if(gate.settingsRequired) "Settings" else "Request")
            }
        }
    }

    @Test fun grantFromNotice() {
        isolated()
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        assertFalse(prefs.getBoolean(permission,false))
        mount()
        ui.onNodeWithTag("allow").assertTextEquals("Request").performClick()
        clickPermission("permission_allow_foreground_only_button")
        ui.onNodeWithTag("allow").assertTextEquals("Granted")
        ui.runOnIdle {
            assertEquals(0,starts)
            assertTrue(prefs.getBoolean(permission,false))
            assertEquals(0,prefs.getInt("$permission.denialsSinceGrant",-1))
        }
    }

    @Test fun requestAgainAfterRevokedGrant() {
        isolated()
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        assertTrue(prefs.getBoolean(permission,false))
        assertEquals(0,prefs.getInt("$permission.denialsSinceGrant",-1))
        mount()
        // The persisted old request must not jump to Android Settings.
        ui.onNodeWithTag("allow").assertTextEquals("Request").performClick()
        clickPermission("permission_deny_button")
        ui.onNodeWithTag("allow").assertTextEquals("Request").performClick()
        clickPermission("permission_deny_and_dont_ask_again_button")
        ui.onNodeWithTag("allow").assertTextEquals("Settings").performClick()
        ui.waitUntil(10_000) { inst.uiAutomation.rootInActiveWindow?.packageName == "com.android.settings" }
        inst.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        ui.waitUntil(10_000) { inst.uiAutomation.rootInActiveWindow?.packageName == context.packageName }
        ui.onNodeWithTag("allow").assertTextEquals("Settings")
        ui.runOnIdle {
            assertEquals(0,starts)
            assertEquals(2,prefs.getInt("$permission.denialsSinceGrant",-1))
        }
    }
}
