package org.openoffline.translator.android

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Bundle
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.core.content.FileProvider
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.inference.SpeechAudio
import org.openoffline.translator.inference.SpeechPlayer
import java.io.File
import java.text.BreakIterator

/** Local synthetic inputs. No gallery writes, camera, microphone, clipboard or playback. */
class ShareLifecycleTest {
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)
    private val inst = InstrumentationRegistry.getInstrumentation()
    private fun fixture() {
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("generatedShares") == "1")
    }

    @Test fun exportedAttachmentsSurviveOpeningAnotherWindow() {
        fixture()
        val app = ui.activity.application
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(30_000) { model.packages.restored.value && !model.busy }
        val bitmap = Bitmap.createBitmap(1000, 300, Bitmap.Config.ARGB_8888)
        Canvas(bitmap).apply {
            drawColor(Color.WHITE)
            drawText("HELLO WORLD", 55f, 160f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.BLACK
                textSize = 66f
            })
        }
        val store = ViewModelStore()
        var png: File? = null
        val wav = ShareExports(File(app.cacheDir, "exports")).create("wav") {
            SpeechPlayer.writeWav(it, SpeechAudio(floatArrayOf(0f, .5f, -.5f), 16000))
        }
        try {
            ui.runOnIdle {
                model.setHistory(false)
                model.changeRecordImages(false)
                model.changeTwoWay(false)
                model.mode = "camera"
                model.chooseLanguage("en", true)
                model.chooseLanguage("ru", false)
                model.selectTranslation("vox")
                model.acceptCameraPhoto(bitmap)
            }
            ui.waitUntil(30_000) { !model.busy }
            ui.runOnIdle {
                assertNull(model.error)
                assertTrue(model.output.isNotBlank())
                model.exportPicture { png = it }
            }
            ui.waitUntil(30_000) { !model.busy && png != null }
            val files = listOf(wav, requireNotNull(png))
            val attachments = files.map {
                FileProvider.getUriForFile(app, app.packageName + ".files", it) to it.readBytes()
            }
            val second = ui.runOnIdle {
                ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory(app))[TranslatorState::class.java]
            }
            // Export cleanup runs on the serial worker before translation.
            ui.runOnIdle {
                second.mode = "text"
                second.changeAutomaticSpeech(false)
                second.changeTwoWay(false)
                second.input = "Good morning."
                second.translate()
            }
            ui.waitUntil(30_000) { !second.busy }
            ui.runOnIdle { assertNull(second.error) }
            for ((uri, bytes) in attachments) {
                assertArrayEquals(bytes, app.contentResolver.openInputStream(uri)!!.use { it.readBytes() })
            }
        } finally {
            ui.runOnIdle { store.clear(); model.resumeCamera(); model.mode = "text" }
            bitmap.recycle()
            wav.delete()
            png?.delete()
        }
    }

    @Test fun longCountFollowsTheLatestDraftAndMatchesPlatformBoundaries() {
        fixture()
        val model = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(30_000) { model.packages.restored.value && !model.busy }
        val input = "Метро A320!\r\n".repeat(256)
        val complex = ("cafe\u0301 " + Character.toChars(0x1F680).concatToString()).repeat(200)
        fun platform(text: String): Int {
            val iterator = BreakIterator.getCharacterInstance()
            iterator.setText(text)
            var count = 0
            while (iterator.next() != BreakIterator.DONE) count++
            return count
        }
        val count = platform(complex)
        ui.runOnIdle { model.mode = "text"; model.input = input }
        ui.runOnIdle { model.input = complex }
        ui.waitUntil(10_000) {
            ui.onAllNodes(hasTestTag("text.source.count") and hasText(count.toString(), substring = true))
                .fetchSemanticsNodes().isNotEmpty()
        }
        val expected = platform(input)
        repeat(15) { assertEquals(expected, visibleTextLength(input)); assertEquals(expected, platform(input)) }
        fun time(f: (String) -> Int): Long {
            val start = System.nanoTime()
            var total = 0
            repeat(80) { total += f(input) }
            assertEquals(expected * 80, total)
            return (System.nanoTime() - start) / 1000
        }
        repeat(3) { round ->
            val oldFirst = round % 2 == 0
            val a = time { if (oldFirst) platform(it) else visibleTextLength(it) }
            val b = time { if (oldFirst) visibleTextLength(it) else platform(it) }
            val before = if (oldFirst) a else b
            val after = if (oldFirst) b else a
            inst.sendStatus(2, Bundle().apply {
                putString("stream", "\nCOUNT_CHECK length=${input.length} calls=80 beforeUs=$before afterUs=$after\n")
            })
        }
    }
}
