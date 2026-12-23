package org.openoffline.translator.android.packages

import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Button
import android.util.Log
import androidx.compose.material3.Text
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.WindowInfo
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.rememberDownloadRequest
import org.openoffline.translator.android.MissingPackageNotice
import org.openoffline.translator.android.SetupDownloadButton
import org.openoffline.translator.android.DownloadNotificationOption
import java.io.File
import java.io.RandomAccessFile
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/** Opt in only in Kat Acceptance on a disconnected AOSP emulator. */
@RunWith(AndroidJUnit4::class)
class LocalPackageTransferTest {
    @get:Rule val ui = createComposeRule()
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun unmeteredConfirmationAndManualRetryResumeOneInterruptedTransfer() = fixture(true) { server, root, repo, tasks ->
        val id = server.pack.id
        val network = AtomicReference(DownloadNetwork(DownloadNetworkState.WIFI, 1))
        val starts = AtomicInteger()
        ui.setContent {
            val request = rememberDownloadRequest(repo, network::get, false,
                { fail("Unmetered downloads must not change mobile data consent") }) { ids, approved ->
                assertEquals(network.get(), approved)
                starts.incrementAndGet()
                repo.checkSpace(ids)
                ids.forEach(repo::start)
            }
            MissingPackageNotice("Get fixture", server.pack.title, PackageStatus()) { request(listOf(id)) }
        }
        val tap = ui.onNodeWithTag("package.download.notice")
        val confirm = ui.onNodeWithTag("download.confirm.start")
        tap.performClick()
        ui.onNodeWithTag("download.confirm.bytes").assertIsDisplayed().assertTextContains("0.5", substring = true)
        ui.onNodeWithTag("download.confirm.cellular").assertDoesNotExist()
        ui.onNodeWithTag("download.confirm.package.fixture").assertTextEquals("Fixture")
        ui.onNodeWithTag("download.confirm.cancel").performClick()
        assertEquals(0, starts.get())
        assertTrue(server.ranges.isEmpty())
        network.set(DownloadNetwork(DownloadNetworkState.WIRED, 2))
        tap.performClick()
        confirm.assertIsDisplayed()
        assertEquals(0, starts.get())
        confirm.performClick()
        val part = File(root, "packages/.downloads/fixture/fixture.partial")
        await(server, repo) { part.length() == server.cut.toLong() }
        repeat(3) { tap.performClick(); repo.start(id) }
        assertEquals(1, tasks.get())
        assertEquals(1, starts.get())
        assertEquals(1, server.ranges.size)
        server.release.countDown()
        await(server, repo) { it.phase == PackagePhase.ERROR }
        assertNull(repo.installedPath(id))
        assertEquals(server.cut.toLong(), part.length())
        assertEquals(3, server.ranges.size)
        val saved = part.readBytes()
        root.freeBytes = 0
        val error = runCatching { repo.checkSpace(listOf(id)) }.exceptionOrNull()
        assertEquals("Недостаточно свободного места. Нужно ещё 135 МБ", error?.message)
        repo.start(id)
        await(server, repo) { it.phase == PackagePhase.ERROR && it.message == error?.message }
        assertArrayEquals(saved, part.readBytes())
        assertEquals(3, server.ranges.size)
        tap.performClick()
        ui.onNodeWithTag("download.confirm.bytes").assertTextContains("0.5", substring = true)
        confirm.performClick()
        ui.onNodeWithTag("download.confirm.space").assertIsDisplayed()
            .assertTextEquals("Not enough free space. Need another 135 MB")
        assertEquals(1, starts.get())
        assertEquals(3, server.ranges.size)
        assertArrayEquals(saved, part.readBytes())
        root.freeBytes = null
        confirm.performClick()
        ui.onNodeWithTag("download.confirm.space").assertDoesNotExist()
        await(server, repo) { it.phase == PackagePhase.INSTALLED }
        assertArrayEquals(server.bytes, requireNotNull(repo.installedPath(id)).readBytes())
        assertFalse(part.exists())
        assertEquals(2, starts.get())
        assertEquals(listOf(null to null) + List(3) { "bytes=" + server.cut + "-" to "\"fixture-v1\"" }, server.ranges.toList())
        Log.i("KatLocalTransfer", "confirmation starts=0 before consent; active tasks=1; space dialog retry; partial=" + saved.size +
            " blocked=" + error?.message + " requests=" + server.ranges + " verified=" + server.bytes.size)
    }

    @Test fun reviewedSetupCanCancelAndRestartWithoutNotificationPermission() = fixture(false) { server, root, repo, tasks ->
        val id = server.pack.id
        val partial = File(root, "packages/.downloads/fixture/fixture.partial")
        val network = DownloadNetwork(DownloadNetworkState.WIFI, 1)
        val starts = AtomicInteger()
        val permission = android.Manifest.permission.POST_NOTIFICATIONS
        val prefs = context.getSharedPreferences("kat-permissions", 0)
        val asked = prefs.getBoolean(permission, false)
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        lateinit var window: WindowInfo
        ui.setContent {
            window = LocalWindowInfo.current
            val request = rememberDownloadRequest(repo, { network }, false, { fail("Unexpected mobile consent") }) { ids, approved ->
                assertEquals(network, approved)
                starts.incrementAndGet()
                ids.forEach(repo::start)
            }
            Column {
                Text("Fixture · 0.5 MB")
                DownloadNotificationOption()
                SetupDownloadButton(request, listOf(id), server.pack.downloadBytes, true)
            }
        }
        val download = ui.onNodeWithTag("setup.download")
        ui.onNodeWithTag("download.notifications").assertIsDisplayed()
        assertEquals(0, starts.get())
        download.performClick()
        ui.onNodeWithTag("download.confirm.start").assertDoesNotExist()
        await(server, repo) { partial.length() == server.cut.toLong() }
        download.performClick()
        assertEquals(1, tasks.get())
        repo.cancel(id)
        server.release.countDown()
        await(server, repo) { it.phase == PackagePhase.ABSENT }
        assertFalse(partial.exists())
        assertNull(repo.installedPath(id))
        download.performClick()
        await(server, repo) { it.phase == PackagePhase.INSTALLED }
        assertArrayEquals(server.bytes, requireNotNull(repo.installedPath(id)).readBytes())
        assertEquals(List(2) { null to null }, server.ranges.toList())
        assertEquals(2, starts.get())
        assertEquals(asked, prefs.getBoolean(permission, false))
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        ui.runOnIdle { assertTrue("The app must keep focus without another system prompt", window.isWindowFocused) }
        Log.i("KatLocalTransfer", "reviewed setup, notifications denied, previously asked=" + asked +
            " starts=2 after active cancel, requests=" + server.ranges + " verified=" + server.bytes.size)
    }

    @Test fun summaryRechecksNetworkSizeAndStorageBeforeStarting() = fixture(false) { server, root, repo, _ ->
        val ids = listOf(server.pack.id)
        val wired = DownloadNetwork(DownloadNetworkState.WIRED, 1)
        val network = AtomicReference(wired)
        val starts = mutableListOf<DownloadNetwork?>()
        val consent = mutableListOf<Boolean>()
        ui.setContent {
            val request = rememberDownloadRequest(repo, network::get, false, { consent.add(it) }) { _, approved ->
                starts.add(approved)
            }
            Column {
                Text("Fixture · 0.5 MB")
                SetupDownloadButton(request, ids, server.pack.downloadBytes, true)
                Button(onClick = request.reviewed(ids, server.pack.downloadBytes / 2)) { Text("Stale estimate") }
            }
        }
        val download = ui.onNodeWithTag("setup.download")
        val confirm = ui.onNodeWithTag("download.confirm.start")
        val cancel = ui.onNodeWithTag("download.confirm.cancel")
        download.performClick()
        confirm.assertDoesNotExist()
        ui.runOnIdle { assertEquals(listOf(wired), starts); starts.clear() }
        ui.onNodeWithText("Stale estimate").performClick()
        ui.onNodeWithTag("download.confirm.bytes").assertIsDisplayed()
        cancel.performClick()
        network.set(wired.copy(handle = 2))
        download.performClick()
        confirm.assertIsEnabled()
        cancel.performClick()
        network.set(DownloadNetwork(DownloadNetworkState.CELLULAR, 3))
        download.performClick()
        confirm.assertIsNotEnabled()
        ui.onNodeWithTag("download.confirm.cellular").assertIsOff().performClick()
        network.set(wired)
        ui.waitUntil(5_000) { ui.onAllNodesWithTag("download.confirm.cellular").fetchSemanticsNodes().isEmpty() }
        ui.runOnIdle { assertTrue(starts.isEmpty()); assertTrue(consent.isEmpty()) }
        cancel.performClick()
        root.freeBytes = 0
        download.performClick()
        ui.onNodeWithTag("download.confirm.space").assertIsDisplayed()
        assertTrue(starts.isEmpty())
        root.freeBytes = null
        confirm.performClick()
        assertEquals(listOf(wired), starts)
        network.set(DownloadNetwork(DownloadNetworkState.EXPENSIVE, 4))
        download.performClick()
        confirm.assertIsNotEnabled()
        ui.onNodeWithTag("download.confirm.cellular").performClick()
        confirm.performClick()
        assertEquals(listOf(wired, network.get()), starts)
        assertEquals(listOf(true), consent)
        assertTrue(server.ranges.isEmpty())
        Log.i("KatLocalTransfer", "one tap on Ethernet; summary checked changed size, network identity and cost; no auto-start; space retry and metered consent callbacks only")
    }

    @Test fun nearFullStorageReportsTheActualShortfallBeforeAnyRequest() = fixture(false) { server, root, repo, _ ->
        val ids = listOf(server.pack.id)
        val required = 128L * 1024 * 1024 + server.bytes.size
        root.freeBytes = required - 1
        val error = runCatching { repo.checkSpace(ids) }.exceptionOrNull()
        assertEquals("Недостаточно свободного места. Нужно ещё 1 МБ", error?.message)
        root.freeBytes = required
        repo.checkSpace(ids)
        assertTrue(server.ranges.isEmpty())
        Log.i("KatLocalTransfer", "synthetic free space one byte short=" + error?.message + " exact fit accepted; requests=0")
    }

    private fun await(server: LoopbackPackageServer, repo: PackageRepository, ready: (PackageStatus) -> Boolean) {
        ui.waitUntil(12_000) {
            server.checkServer()
            val state = repo.states.value.getValue(server.pack.id)
            if (ready(state)) true else {
                check(state.phase != PackagePhase.ERROR) { state.toString() }
                false
            }
        }
    }

    private class Storage(path: String) : File(path) {
        @Volatile var freeBytes: Long? = null
        override fun getUsableSpace() = freeBytes ?: super.getUsableSpace()
    }

    private fun fixture(failRetries: Boolean, test: (LoopbackPackageServer, Storage, PackageRepository, AtomicInteger) -> Unit) {
        assumeTrue(InstrumentationRegistry.getArguments().getString("localTransfer") == "1")
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE == "ranchu")
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        LoopbackPackageServer(failRetries).use { server ->
            val root = Storage(Files.createTempDirectory(context.cacheDir.toPath(), "kat-loopback-").toString())
            val tasks = AtomicInteger()
            val repo = PackageRepository(context, root, listOf(server.pack)) {
                tasks.incrementAndGet()
                ResumableDownload(openConnection = server::connect)
            }
            try {
                ui.waitUntil(5_000) { repo.restored.value }
                test(server, root, repo, tasks)
            } finally {
                server.release.countDown()
                repo.close()
                ui.waitUntil(5_000) {
                    runCatching {
                        RandomAccessFile(File(root, "packages/.lock"), "rw").channel.use { channel ->
                            channel.tryLock()?.use { true } ?: false
                        }
                    }.getOrDefault(false)
                }
                root.deleteRecursively()
            }
        }
    }
}
