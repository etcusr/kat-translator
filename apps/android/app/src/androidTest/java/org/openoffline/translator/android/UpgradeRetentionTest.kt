package org.openoffline.translator.android

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.*
import java.io.File
import java.security.MessageDigest

/** Compile the same probes against each version. Each phase gets a new instrumentation process. */
@RunWith(AndroidJUnit4::class)
class UpgradeRetentionTest {
    @get:Rule val ui = createComposeRule()
    private val inst get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = inst.targetContext
    private val permissions = listOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO,
        Manifest.permission.POST_NOTIFICATIONS)

    private fun phase(): Boolean {
        val name = InstrumentationRegistry.getArguments().getString("upgrade")
        assumeTrue(name == "before" || name == "after")
        assumeTrue(context.packageName == "org.openoffline.translator.android.acceptance" &&
            Build.HARDWARE == "ranchu" && Build.VERSION.SDK_INT == 36)
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        permissions.forEach { assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(it)) }
        return name == "before"
    }

    private fun report(line: String) = inst.sendStatus(0, Bundle().apply {
        putString("stream", "\nUpgrade $line\n")
    })

    @Test fun denyAccessInSystemDialogs() {
        assumeTrue(phase())
        val automation = inst.uiAutomation
        automation.serviceInfo = automation.serviceInfo.apply {
            flags = flags or AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
        }
        // Exercise Android's actual permission decisions without opening a camera or starting capture.
        ui.setContent {
            Column {
                permissions.forEach { permission ->
                    val gate = rememberRuntimePermission(permission)
                    Button(onClick = gate.request) { Text(permission) }
                }
            }
        }
        for (permission in permissions) {
            ui.onNodeWithText(permission).performClick()
            ui.waitUntil(10_000) {
                automation.rootInActiveWindow?.findAccessibilityNodeInfosByViewId(
                    "com.android.permissioncontroller:id/permission_deny_button"
                )?.firstOrNull()?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true
            }
            ui.waitUntil(10_000) { automation.rootInActiveWindow?.packageName == context.packageName }
            assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        }
        report("denied camera microphone notifications through Android")
    }

    @Test fun installedPackages() {
        val before = phase()
        LoopbackPackageServer(false).use { server ->
            server.release.countDown()
            val single = server.pack.copy(id = "upgrade-single")
            val parts = listOf("head.bin", "nested/body.bin").mapIndexed { index, path ->
                single.parts.single().copy(id = "part$index", path = path)
            }
            val group = single.copy(id = "upgrade-folder", kind = PackageKind.FILES, parts = parts,
                files = parts.map { PackageEntry(it.path, it.byteCount, it.sha256) })
            val catalog = listOf(single, group)
            // Same on-device packages directory used by Kat. Only the test catalog and local TLS differ.
            PackageRepository(context, null, catalog) {
                check(before) { "No transfer allowed on restore" }
                ResumableDownload(openConnection = server::connect)
            }.use { repo ->
                ui.waitUntil(5_000) { repo.restored.value }
                val evidence = mutableListOf<File>()
                for (pack in catalog) {
                    if (before) {
                        assertNull(repo.installedPath(pack.id))
                        repo.start(pack.id)
                        ui.waitUntil(30_000) { !repo.states.value.getValue(pack.id).busy }
                    }
                    val status = repo.states.value.getValue(pack.id)
                    assertEquals(status.message, PackagePhase.INSTALLED, status.phase)
                    val path = requireNotNull(repo.installedPath(pack.id))
                    for (file in pack.files) {
                        val installed = requireNotNull(repo.file(pack.id, file.path))
                        assertArrayEquals(server.bytes, installed.readBytes())
                        evidence.add(installed)
                    }
                    evidence.add(File(path.parentFile, pack.id + ".receipt.json"))
                }
                server.checkServer()
                if (before) assertTrue(server.ranges.size >= 3) else {
                    assertTrue(server.ranges.isEmpty())
                    assertEquals(2, repo.startupCachedPackages)
                    assertEquals(0, repo.startupFullVerifications)
                }
                report("packages=${fingerprint(evidence)} files=3 receipts=2 " +
                    "cached=${repo.startupCachedPackages} requests=${server.ranges.size}")
            }
        }
    }

    private fun fingerprint(files: List<File>): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(256 * 1024)
        files.forEach { file ->
            check(file.isFile && file.length() > 0)
            digest.update("${file.name}\t${file.length()}\n".toByteArray())
            file.inputStream().use { stream ->
                while (true) {
                    val n = stream.read(buffer)
                    if (n < 0) break
                    digest.update(buffer, 0, n)
                }
            }
        }
        return PackageIntegrity.hex(digest.digest())
    }

    @Test fun launcherAndHistory() {
        val before = phase()
        val launch = requireNotNull(context.packageManager.getLaunchIntentForPackage(context.packageName))
        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            lateinit var state: TranslatorState
            scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
            val repo = state.packages
            ui.waitUntil(60_000) { repo.restored.value && !state.probing && !state.busy }
            if (before) {
                ui.onNodeWithTag("sheet.close").performClick()
                ui.openModels()
                val tag = "model.select." + PackageCatalog.VOX_ID
                ui.onNodeWithTag("models.list").performScrollToNode(hasTestTag(tag))
                ui.onNodeWithTag(tag).performClick().assertIsSelected()
                ui.onNodeWithTag("sheet.close").performClick()
                ui.runOnIdle {
                    assertTrue(state.history.isEmpty())
                    state.changeAutomaticLoad(false)
                    state.changeMemorySaving(true)
                    state.setHistory(true)
                    state.changeRecordAudio(false)
                    state.changeRecordImages(false)
                    state.setHistoryLimits(37, 11)
                    state.setMediaLimits("audio", 4, 7)
                    state.setMediaLimits("image", 3, 8)
                }
            }
            ui.onNodeWithTag("mode.text").performClick()
            if (before) ui.onNodeWithTag("language.swap").performClick()
            ui.runOnIdle {
                assertEquals("en", state.source)
                assertEquals("ru", state.target)
                assertFalse(state.twoWay)
                assertEquals("vox", state.translationModel)
                assertEquals("vox", state.resolvedPairModel)
                assertTrue(state.memorySaving)
                assertFalse(state.automaticLoad || state.automaticSpeech || state.planEnabled)
                assertFalse(state.recordAudio || state.recordImages)
                assertEquals(listOf(37, 11, 4, 7, 3, 8), listOf(state.historyCount, state.historyDays,
                    state.audioCount, state.audioDays, state.imageCount, state.imageDays))
                assertEquals(before, state.recordHistory)
                assertTrue(state.input.isEmpty() && state.output.isEmpty())
            }
            val sample = "Coffee costs five dollars."
            val result = "Кофе стоит пять долларов."
            val prior = ui.runOnIdle { state.history }
            if (!before) {
                assertEquals(sample, prior.single().original)
                assertEquals(result, prior.single().translated)
                assertTrue(repo.startupCachedPackages >= 1)
                assertEquals(0, repo.startupFullVerifications)
            }
            ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(sample)
            ui.onNodeWithTag("text.translate").performClick()
            ui.waitUntil(30_000) { !state.busy }
            ui.runOnIdle {
                assertNull(state.error)
                assertEquals(result, state.output)
                if (before) state.setHistory(false) else assertEquals(prior, state.history)
                assertEquals(sample, state.history.single().original)
                assertEquals(result, state.history.single().translated)
            }
            val vox = requireNotNull(repo.installedPath(PackageCatalog.VOX_ID))
            val receipt = File(vox.parentFile, PackageCatalog.VOX_ID + ".receipt.json")
            report("vox=${fingerprint(listOf(vox, receipt))} cached=${repo.startupCachedPackages} " +
                "EN-RU, selected vox, text/audio/image history off, saved entry retained")
            if (!before) {
                ui.onNodeWithTag("mode.voice").performClick()
                ui.onNodeWithTag("voice.import").performScrollTo().performClick()
                ui.waitUntil(10_000) { inst.uiAutomation.rootInActiveWindow?.packageName == "com.android.documentsui" }
                inst.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
                ui.waitUntil(10_000) { inst.uiAutomation.rootInActiveWindow?.packageName == context.packageName }
                ui.onNodeWithTag("voice.import").performScrollTo().assertIsDisplayed()
                ui.runOnIdle { assertFalse(state.recording || state.busy); assertEquals(prior, state.history) }
                report("OpenDocument cancellation returned to Voice")
            }
            phase()
        }
    }
}
