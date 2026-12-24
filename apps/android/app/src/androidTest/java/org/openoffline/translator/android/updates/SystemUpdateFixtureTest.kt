package org.openoffline.translator.android.updates

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.MainActivity
import org.openoffline.translator.android.UiTestEnvironment
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Runs only on an explicitly enabled, isolated ARM64 emulator with a synthetic updater fixture package.
 * The production Kat package is never installed or updated by this test. It exercises the real session
 * writer and Android's visible, user-action-required install confirmation.
 */
@RunWith(AndroidJUnit4::class)
class SystemUpdateFixtureTest {
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)
    private val inst get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = inst.targetContext
    private val manager get() = context.packageManager
    private val installer get() = manager.packageInstaller
    private val fixturePackage = "org.openoffline.translator.android.updaterfixture"
    private val prefs get() = context.getSharedPreferences("kat.update.fixture.test", Context.MODE_PRIVATE)
    private val fixtures get() = File(context.getExternalFilesDir(null), "update-fixture")
    private val directory get() = File(context.cacheDir, "update-fixture-test")

    private fun guard() = assumeTrue(Build.HARDWARE == "ranchu" && Build.VERSION.SDK_INT >= 33 &&
        context.packageName.endsWith(".acceptance") &&
        InstrumentationRegistry.getArguments().getString("syntheticAppUpdateFixture") == "1")

    private fun poll(check: () -> Boolean) {
        val until = SystemClock.elapsedRealtime() + 30_000
        while (SystemClock.elapsedRealtime() < until) {
            if (check()) return
            SystemClock.sleep(200)
        }
        fail("Timed out waiting for fixture state")
    }

    private fun find(root: AccessibilityNodeInfo?, condition: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo? {
        if (root == null) return null
        if (condition(root)) return root
        for (i in 0 until root.childCount) find(root.getChild(i), condition)?.let { return it }
        return null
    }

    private fun waitNode(condition: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo {
        val until = SystemClock.elapsedRealtime() + 30_000
        while (SystemClock.elapsedRealtime() < until) {
            inst.uiAutomation.rootInActiveWindow?.let { root -> find(root, condition)?.let { return it } }
            SystemClock.sleep(200)
        }
        error("Expected system confirmation control not found")
    }

    private fun click(node: AccessibilityNodeInfo) {
        var current: AccessibilityNodeInfo? = node
        repeat(5) {
            if (current?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true) return
            current = current?.parent
        }
        error("Could not activate system control")
    }

    private fun allowInstallSource() {
        if (manager.canRequestPackageInstalls()) return
        inst.runOnMainSync {
            ui.activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
        }
        // AOSP 36's Settings SPA uses a checkable Compose View, not android.widget.Switch.
        // Match the exact synthetic app title and the named install-source control before tapping.
        waitNode { it.packageName?.toString() == "com.android.settings" && it.text?.toString() == "Kat Acceptance" }
        val toggle = waitNode {
            it.packageName?.toString() == "com.android.settings" && it.isCheckable && !it.isChecked &&
                (find(it) { child -> child.text?.toString() == "Allow from this source" } != null ||
                    it.className?.toString()?.contains("Switch") == true || it.viewIdResourceName?.contains("switch") == true)
        }
        click(toggle)
        poll { manager.canRequestPackageInstalls() }
        inst.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    }

    private fun sha(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val bytes = ByteArray(64 * 1024)
            while (true) { val size = input.read(bytes); if (size < 0) break; digest.update(bytes, 0, size) }
        }
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
    }

    private fun release(file: File, id: ApkIdentity) =
        UpdateRelease(id.version, id.versionCode, id.minSdk, file.length(), sha(file), mapOf("en" to "Synthetic test fixture."))

    private fun downloadFixture(): Pair<File, UpdateRelease> {
        val old = File(fixtures, "fixture-v1.apk")
        val candidate = File(fixtures, "fixture-v2.apk")
        val wrong = File(fixtures, "fixture-v2-wrong.apk")
        val validator = ApkValidation(context)
        val oldId = validator.inspect(old)
        val newId = validator.inspect(candidate)
        val wrongId = validator.inspect(wrong)
        assertEquals(fixturePackage, oldId.packageName)
        assertEquals(fixturePackage, newId.packageName)
        assertEquals(fixturePackage, wrongId.packageName)
        assertEquals(1L, oldId.versionCode)
        assertEquals(2L, newId.versionCode)
        assertEquals(setOf("arm64-v8a"), newId.abis)
        assertTrue(oldId.signerSha256.isNotEmpty())
        assertEquals(oldId.signerSha256, newId.signerSha256)
        assertNotEquals(oldId.signerSha256, wrongId.signerSha256)
        val release = release(candidate, newId)
        // The real updater must reject a fixture package. Exercise the same policy with the actual
        // parsed certificate sets, version and ABI, substituting only the fixed expected package in this unit of proof.
        assertThrows(UpdateIntegrityFailure::class.java) { validator.verify(candidate, release) }
        val current = oldId.copy(packageName = UpdateChannel.PACKAGE)
        verifyUpdateIdentity(current, newId.copy(packageName = UpdateChannel.PACKAGE), release, 36, setOf("arm64-v8a"))
        assertThrows(UpdateIntegrityFailure::class.java) {
            verifyUpdateIdentity(current, wrongId.copy(packageName = UpdateChannel.PACKAGE), release, 36, setOf("arm64-v8a"))
        }
        assertThrows(UpdateIntegrityFailure::class.java) {
            verifyUpdateIdentity(current, current, release(old, oldId), 36, setOf("arm64-v8a"))
        }
        directory.mkdirs()
        val downloaded = File(directory, "download.apk")
        // In-process fixture transport, no cloud or live feed. Uses the exact production bounded download.
        val client = UpdateClient { url: URL ->
            assertEquals(release.url, url.toString())
            object : HttpURLConnection(url) {
                override fun connect() {}
                override fun disconnect() {}
                override fun usingProxy() = false
                override fun getResponseCode() = 200
                override fun getHeaderField(name: String?) = if (name == "Content-Length") candidate.length().toString() else null
                override fun getInputStream() = candidate.inputStream()
            }
        }
        client.download(release, downloaded, UpdateCancellation()) {}
        assertEquals(release.sha256, sha(downloaded))
        assertEquals(newId, validator.inspect(downloaded))
        return downloaded to release
    }

    private class StatusReceiver(private val context: Context, id: Int) : AutoCloseable {
        private val events = LinkedBlockingQueue<Intent>()
        private val action = "${context.packageName}.TEST_UPDATE_$id"
        private val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) { events.offer(Intent(intent)) }
        }
        init { context.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED) }
        val pending: PendingIntent = PendingIntent.getBroadcast(context, id, Intent(action).setPackage(context.packageName),
            PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_MUTABLE)
        fun next(): Intent = requireNotNull(events.poll(30, TimeUnit.SECONDS)) { "No OS installer callback" }
        override fun close() { context.unregisterReceiver(receiver); pending.cancel() }
    }

    @Suppress("DEPRECATION")
    private fun confirmSystemWindow(status: Intent, positive: Boolean) {
        assertEquals(PackageInstaller.STATUS_PENDING_USER_ACTION, status.getIntExtra(PackageInstaller.EXTRA_STATUS, -999))
        val action = requireNotNull(status.getParcelableExtra<Intent>(Intent.EXTRA_INTENT))
        inst.runOnMainSync { ui.activity.startActivity(action) }
        waitNode { it.text?.toString()?.contains("Kat Update Fixture", true) == true }
        val button = waitNode {
            val text = it.text?.toString()?.lowercase().orEmpty()
            if (positive) text == "update" || text == "install" else text == "cancel"
        }
        click(button)
    }

    @Test fun cancelSystemConfirmation() {
        guard()
        allowInstallSource()
        val (file, release) = downloadFixture()
        val id = stageUpdateSession(installer, fixturePackage, file, release, UpdateCancellation())
        try {
            StatusReceiver(context, id).use { receiver ->
                installer.openSession(id).use { it.commit(receiver.pending.intentSender) }
                confirmSystemWindow(receiver.next(), positive = false)
                val result = receiver.next().getIntExtra(PackageInstaller.EXTRA_STATUS, -999)
                assertEquals(PackageInstaller.STATUS_FAILURE_ABORTED, result)
            }
        } finally {
            runCatching { installer.abandonSession(id) }
            directory.deleteRecursively()
        }
    }

    @Test fun leavePendingForProcessDeath() {
        guard()
        allowInstallSource()
        val (file, release) = downloadFixture()
        val id = stageUpdateSession(installer, fixturePackage, file, release, UpdateCancellation())
        var retained = false
        try {
            StatusReceiver(context, id).use { receiver ->
                installer.openSession(id).use { it.commit(receiver.pending.intentSender) }
                val status = receiver.next()
                assertEquals(PackageInstaller.STATUS_PENDING_USER_ACTION, status.getIntExtra(PackageInstaller.EXTRA_STATUS, -999))
                assertTrue(prefs.edit().putInt("session", id).commit())
                assertNotNull(installer.getSessionInfo(id))
                retained = true
            }
        } finally {
            if (!retained) runCatching { installer.abandonSession(id) }
            directory.deleteRecursively()
        }
    }

    @Test fun leaveUncommittedDuringCopyForProcessDeath() {
        guard()
        allowInstallSource()
        val (file, release) = downloadFixture()
        var persisted = -1
        var waiting = false
        // The host force-stops ONLY the synthetic acceptance process after this test sends its marker.
        // Session ID is already persisted, bytes have been written, but digest/fsync/commit have not completed.
        stageUpdateSession(installer, fixturePackage, file, release, UpdateCancellation(), onCreated = { id ->
            val info = requireNotNull(installer.getSessionInfo(id))
            assertEquals(context.packageName, info.installerPackageName)
            assertEquals(fixturePackage, info.appPackageName)
            assertTrue(prefs.edit().putInt("session", id).commit())
            persisted = id
        }, progress = { bytes ->
            if (!waiting && bytes > 0) {
                waiting = true
                assertTrue(persisted >= 0)
                assertEquals(persisted, prefs.getInt("session", -1))
                inst.sendStatus(2, android.os.Bundle().apply { putString("stream", "\nUPDATER_FIXTURE_STAGED_ID_PERSISTED\n") })
                SystemClock.sleep(120_000)
                error("Expected host to stop isolated process during staging")
            }
        })
    }

    @Test fun recoverPendingAfterProcessDeath() {
        guard()
        val id = prefs.getInt("session", -1)
        assertTrue(id >= 0)
        // The process has been force-stopped by the host. A surviving session is abandoned explicitly.
        val info = installer.getSessionInfo(id)
        if (info != null) {
            assertEquals(context.packageName, info.installerPackageName)
            assertEquals(fixturePackage, info.appPackageName)
            installer.abandonSession(id)
        }
        inst.sendStatus(2, android.os.Bundle().apply { putString("stream", "\nUPDATER_FIXTURE_RECOVERED_OWN_SESSION=${info != null}\n") })
        poll { installer.getSessionInfo(id) == null }
        prefs.edit().remove("session").commit()
    }

    @Test fun approveSystemConfirmationAndReplaceFixture() {
        guard()
        allowInstallSource()
        val (file, release) = downloadFixture()
        val id = stageUpdateSession(installer, fixturePackage, file, release, UpdateCancellation())
        try {
            StatusReceiver(context, id).use { receiver ->
                installer.openSession(id).use { it.commit(receiver.pending.intentSender) }
                confirmSystemWindow(receiver.next(), positive = true)
                val result = receiver.next().getIntExtra(PackageInstaller.EXTRA_STATUS, -999)
                assertEquals(PackageInstaller.STATUS_SUCCESS, result)
            }
        } finally {
            runCatching { installer.abandonSession(id) }
            directory.deleteRecursively()
        }
    }
}
