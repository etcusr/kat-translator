package org.openoffline.translator.android

import android.Manifest
import android.app.ActivityManager
import android.app.NotificationManager
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.*
import java.util.concurrent.atomic.AtomicInteger

/** Opt in on a disconnected acceptance emulator with bundled Vox. Never grant notifications. */
@RunWith(AndroidJUnit4::class)
class DeniedNotificationServiceTest {
    private val ui = createAndroidComposeRule<ComponentActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun foregroundServiceAcceptsTwoExplicitActionsAfterDenial() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("notificationService") == "1")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE == "ranchu" && Build.VERSION.SDK_INT >= 33)
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        val permission = Manifest.permission.POST_NOTIFICATIONS
        val preferences = context.getSharedPreferences("kat-permissions", 0)
        val asked = preferences.getBoolean(permission, false)
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        val notifications = context.getSystemService(NotificationManager::class.java)
        val manager = context.getSystemService(ActivityManager::class.java)
        @Suppress("DEPRECATION")
        fun running() = manager.getRunningServices(100).any { it.service.className == PackageDownloadService::class.java.name }
        val id = PackageCatalog.VOX_ID
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        val repo = state.packages
        ui.waitUntil(60_000) { repo.restored.value }
        val model = requireNotNull(repo.installedPath(id)) { "Use a debug acceptance build with bundled VoxNexus" }
        val stamp = model.lastModified() to model.length()
        val callbacks = AtomicInteger()
        ui.setContent {
            val request = rememberPackageDownload(state) { callbacks.incrementAndGet() }
            Column {
                DownloadNotificationOption()
                Button(onClick = { request(listOf(id)) }, modifier = Modifier.testTag("cached")) { Text("Check cached package") }
            }
        }
        val action = ui.onNodeWithTag("cached")
        if (!asked) {
            ui.onNodeWithTag("download.notifications").performClick()
            clickPermission("permission_deny_button")
            ui.waitUntil(5_000) { ui.activity.hasWindowFocus() }
        }
        assertTrue(preferences.getBoolean(permission, false))
        assertFalse(notifications.areNotificationsEnabled())
        assertEquals(0, callbacks.get())
        repeat(2) { attempt ->
            // QUEUED is transient for a cached file. Collect synchronously on the producer thread.
            val queued = CoroutineScope(Dispatchers.Unconfined).launch {
                repo.states.first { it[id]?.phase == PackagePhase.QUEUED }
            }
            try {
                action.performClick()
                ui.waitUntil(10_000) { callbacks.get() == attempt + 1 && queued.isCompleted }
                ui.waitUntil(10_000) { repo.states.value[id]?.phase == PackagePhase.INSTALLED && !running() }
                assertEquals(stamp, model.lastModified() to model.length())
                assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
                ui.runOnIdle { assertTrue(ui.activity.hasWindowFocus()) }
            } finally { queued.cancel() }
        }
        assertFalse(notifications.activeNotifications.any { it.tag == "package:$id" })
        Log.i("KatLocalTransfer", "notifications denied, already asked=" + asked +
            " cached Vox service queued and stopped twice, no model replacement or completion notification")
    }
}
