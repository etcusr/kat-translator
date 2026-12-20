package org.openoffline.translator.android

import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Synthetic levels drive the production control. No microphone or models are needed. */
class RecordingButtonFaceTest {
    @get:Rule val ui = createComposeRule()
    private val levels = mutableStateOf<MicrophoneActivity?>(null)
    private val paused = mutableStateOf(false)
    private val reduced = mutableStateOf(false)

    private fun mount() {
        ui.mainClock.autoAdvance = false
        ui.setContent {
            Box(Modifier.size(330.dp, 174.dp).background(Color.Black).testTag("stage"),
                contentAlignment = Alignment.Center) {
                RecordingButtonFace(levels.value != null, paused.value, levels.value,
                    Modifier.size(144.dp).testTag("control"), reduced.value)
            }
        }
        ui.mainClock.advanceTimeBy(64)
        ui.waitForIdle()
    }

    private fun frame(afterMs: Long = 224): ImageBitmap {
        ui.mainClock.advanceTimeBy(afterMs)
        ui.waitForIdle()
        return ui.onNodeWithTag("stage").captureToImage()
    }

    /** At 0.801 diameters from the centre we sample a visible bar outside the button. */
    private fun signal(frame: ImageBitmap): Pair<Int,Float> {
        val pixels = frame.toPixelMap()
        val x = frame.width / 2 + with(ui.density) { (144.dp.toPx() * .801f).toInt() }
        val count = (0 until frame.height).count { pixels[x,it].green > .03f }
        return count to pixels[x, frame.height / 2].green
    }

    @Test fun meterInterpolatesBehindTheButtonAndResetsWithoutRelayout() {
        mount()
        val position = ui.onNodeWithTag("control").fetchSemanticsNode().boundsInRoot
        assertEquals(0, signal(frame()).first)
        levels.value = MicrophoneActivity.quiet
        val quiet = signal(frame())
        var full = MicrophoneActivity.quiet
        repeat(25) { full = full.sample(.3f, true, 0) }
        levels.value = full
        val moving = signal(frame(80))
        val peakFrame = frame()
        val peak = signal(peakFrame)
        assertTrue("quiet=$quiet moving=$moving peak=$peak", quiet.first in 1 until moving.first && moving.first < peak.first)
        assertTrue(peak.second > .40f)
        val pixels = peakFrame.toPixelMap()
        val y = peakFrame.height / 2
        val x = peakFrame.width / 2
        val d = with(ui.density) { 144.dp.toPx() }
        assertTrue(pixels[x,y].green > .90f) // stop
        assertTrue(pixels[x+(d*.267f).toInt(),y].green < .16f) // opaque disc
        assertTrue(pixels[x+(d*1.068f).toInt(),y].green < peak.second*.25f) // faded edge
        paused.value = true
        val pause = signal(frame(32))
        assertEquals(quiet.first.toDouble(),pause.first.toDouble(),2.0)
        assertTrue(pause.second < quiet.second)
        paused.value = false
        levels.value = MicrophoneActivity.quiet
        assertEquals(quiet, signal(frame()))
        levels.value = null
        assertEquals(0, signal(frame()).first)
        assertEquals(position, ui.onNodeWithTag("control").fetchSemanticsNode().boundsInRoot)
    }

    @Test fun reducedMotionChangesBrightnessInsteadOfHeight() {
        reduced.value = true
        levels.value = MicrophoneActivity.quiet
        mount()
        val quiet = signal(frame())
        repeat(25) { levels.value = levels.value!!.sample(.3f, true, 0) }
        val active = signal(frame(32))
        assertTrue(active.second > quiet.second * 3)
        assertEquals(quiet.first.toDouble(), active.first.toDouble(), 2.0)
        assertEquals(active, signal(frame()))
    }

    @Test fun samplesScrollFromRightToLeft() {
        mount()
        var history = MicrophoneActivity.quiet
        repeat(25) { history = history.sample(.003f, false, 32) }
        history = history.sample(.3f, true, 12)
        levels.value = history
        val before = signal(frame())
        repeat(3) { history = history.sample(.003f, false, 12) }
        levels.value = history
        assertTrue(signal(frame()).first > before.first * 3)
    }
    /** Optional visual check on the test emulator; never records or saves audio. */
    @Test fun renderSyntheticRecordingPreview() {
        val registry = InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("renderMeter") == "true")
        mount()
        val out = File(registry.targetContext.cacheDir, "meter").apply { mkdirs() }
        var index = 0
        fun save() {
            val bitmap = frame(48).asAndroidBitmap()
            File(out, "frame-%03d.png".format(java.util.Locale.US,index++)).outputStream().use {
                check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
            }
        }
        repeat(5) { save() }
        var history = MicrophoneActivity.quiet
        val samples = listOf(.003f,.006f,.04f,.1f,.13f,.018f,.008f,.07f,.19f,.17f,.08f,.025f,.01f,.003f,
            .005f,.016f,.042f,.18f,.06f,.022f,.004f,.003f,.035f,.09f,.04f,.01f,.003f,.005f,
            .008f,.026f,.055f,.14f,.094f,.08f,.014f,.004f,.002f,.003f)
        for (rms in samples) {
            history = history.sample(rms, rms > .006f, 20)
            levels.value = history
            repeat(2) { save() }
        }
        paused.value = true
        levels.value = MicrophoneActivity.quiet
        repeat(8) { save() }
        levels.value = null
        repeat(5) { save() }
        assertEquals(94,index)
    }
}
