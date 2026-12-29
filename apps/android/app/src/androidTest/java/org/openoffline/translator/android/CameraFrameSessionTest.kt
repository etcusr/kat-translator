package org.openoffline.translator.android

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Bundle
import android.os.SystemClock
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.openoffline.translator.android.camera.CameraFrame
import org.openoffline.translator.android.packages.PackageCatalog
import org.openoffline.translator.inference.VoxEngine

/** Generated frames only. No camera permission, sensors, playback or activity. */
class CameraFrameSessionTest {
    @get:org.junit.Rule val environment = UiTestEnvironment.wrap()
    private val inst = InstrumentationRegistry.getInstrumentation()
    private fun report(msg: String) = inst.sendStatus(2, Bundle().apply {
        putString("stream", "\nCAMERA_CHECK $msg\n")
    })

    private fun waitFor(predicate: () -> Boolean) {
        val end = SystemClock.elapsedRealtime() + 60_000
        while (true) {
            var ready = false
            inst.runOnMainSync { ready = predicate() }
            if (ready) return
            check(SystemClock.elapsedRealtime() < end) { "Timed out waiting for the synthetic frame" }
            Thread.sleep(25)
        }
    }

    @Test fun staticImageWaitsForRefreshAndNewRevisionForcesAnotherRead() {
        val app = inst.targetContext.applicationContext as Application
        assumeTrue(app.packageName.endsWith(".acceptance"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("generatedCamera") == "1")
        val owner = ViewModelStore()
        lateinit var state: TranslatorState
        fun frame(revision: Long): CameraFrame {
            val bmp = Bitmap.createBitmap(1000, 360, Bitmap.Config.ARGB_8888)
            Canvas(bmp).apply {
                drawColor(Color.WHITE)
                drawText("HELLO WORLD", 60f, 160f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.BLACK
                    textSize = 66f
                })
            }
            return CameraFrame(bmp, revision) {}
        }
        try {
            inst.runOnMainSync {
                state = ViewModelProvider(owner, ViewModelProvider.AndroidViewModelFactory(app))[TranslatorState::class.java]
                state.mode = "camera"
                state.chooseLanguage("en", true)
                state.chooseLanguage("ru", false)
                state.changeTwoWay(false)
            }
            waitFor { state.packages.restored.value && !state.busy }
            val first = frame(1)
            val repeat = frame(1)
            val next = frame(2)
            inst.runOnMainSync { state.receiveCameraFrame(first) { true } }
            waitFor { !state.liveCameraProcessing }
            inst.runOnMainSync {
                assertTrue(first.bitmap.isRecycled)
                val overlay = checkNotNull(state.liveCameraOverlay) { state.liveCameraMessage.orEmpty() }
                assertEquals(1000, overlay.width)
                state.receiveCameraFrame(repeat) { true }
                assertTrue(repeat.bitmap.isRecycled)
                assertFalse(state.liveCameraProcessing)
                assertSame(overlay, state.liveCameraOverlay)
                state.receiveCameraFrame(next) { true }
                assertTrue(state.liveCameraProcessing)
                assertNull(state.liveCameraOverlay)
            }
            waitFor { !state.liveCameraProcessing }
            inst.runOnMainSync {
                assertNotNull(state.liveCameraOverlay)
                assertTrue(next.bitmap.isRecycled)
                state.stopLiveCamera()
                assertNull(state.liveCameraOverlay)
                assertNull(state.liveCameraMessage)
            }
            report("repeat skipped, revision refreshed")
        } finally { inst.runOnMainSync { owner.clear() } }
    }

    @Test fun emptyBilingualFrameDoesNotAskForDirection() {
        val app = inst.targetContext.applicationContext as Application
        assumeTrue(app.packageName.endsWith(".acceptance"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("generatedCamera") == "1")
        val owner = ViewModelStore()
        lateinit var state: TranslatorState
        fun blank() = Bitmap.createBitmap(800, 360, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        try {
            inst.runOnMainSync {
                state = ViewModelProvider(owner, ViewModelProvider.AndroidViewModelFactory(app))[TranslatorState::class.java]
                state.mode = "camera"
                state.chooseLanguage("en", true)
                state.chooseLanguage("es", false)
                state.changeTwoWay(true)
                assertNotNull(state.dialog)
            }
            waitFor { state.packages.restored.value && !state.busy }
            inst.runOnMainSync { state.receiveCameraFrame(CameraFrame(blank(), 1L) {}) { true } }
            waitFor { !state.liveCameraProcessing }
            inst.runOnMainSync {
                assertNull(state.liveCameraOverlay)
                assertEquals(state.text("Наведите камеру на текст","Point the camera at text"), state.liveCameraMessage)
                state.acceptCameraPhoto(blank())
            }
            waitFor { !state.busy }
            inst.runOnMainSync {
                assertNull(state.pendingPair)
                assertEquals(state.text("Текст не найден. Измените область или язык.",
                    "No text found. Change the crop or source language."), state.error)
                state.resumeCamera()
            }
        } finally { inst.runOnMainSync { owner.clear() } }
    }

    @Test fun repeatedLabelsKeepTheSameTranslations() {
        val app = inst.targetContext.applicationContext as Application
        assumeTrue(app.packageName.endsWith(".acceptance"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("generatedCamera") == "1")
        val packages = org.openoffline.translator.android.packages.PackageDownloads.repository(app)
        waitFor { packages.restored.value }
        val route = CameraTranslation.Route("en", "ru", "vox", true)
        val lines = List(3) { listOf("Entrance", "Exit", "Ticket office") }.flatten()
        packages.acquire(PackageCatalog.VOX_ID).use {
            VoxEngine(requireNotNull(packages.installedPath(PackageCatalog.VOX_ID)).path).use { engine ->
                fun infer(line: String) = checkNotNull(engine.translate(line, "en", "ru")).text
                lines.distinct().forEach { infer(it) }
                repeat(3) { round ->
                    var calls = 0
                    fun run(reuse: Boolean): Pair<List<String>,Long> {
                        val start = SystemClock.elapsedRealtime()
                        val text = if (reuse) CameraTranslation().translate(lines, route, {}) {
                            calls++
                            infer(it)
                        }.map { it.text } else lines.map { infer(it) }
                        return text to (SystemClock.elapsedRealtime()-start)
                    }
                    val a = run(round % 2 == 0)
                    val b = run(round % 2 != 0)
                    assertEquals(a.first, b.first)
                    assertTrue(a.first.all { it.isNotBlank() })
                    assertEquals(3, calls)
                    val (before, after) = if (round % 2 == 0) b.second to a.second else a.second to b.second
                    report("labels=9 distinct=3 beforeMs=$before afterMs=$after")
                }
            }
        }
    }
}
