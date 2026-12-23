package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Explicit opt-in on an empty acceptance emulator. Delete only the entry created by this test. */
class PhotoHistoryPolicyTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun imageRetentionIsIndependentOfTextAndOfThePickerSource() {
        assumeTrue(Build.HARDWARE == "ranchu" && context.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticHistory") == "1")
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(30_000) { state.packages.restored.value && !state.busy }
        val archive = File(context.filesDir, "history")
        fun pngs() = requireNotNull(archive.listFiles()).filter { it.extension == "png" }
        assumeTrue(ui.runOnIdle {
            state.history.isEmpty() && !state.recordHistory && !state.recordImages && !state.needsFirstSetup &&
                state.installed && state.planMode == PlanMode.OFFLINE
        } && pngs().isEmpty())
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
        ui.runOnIdle {
            state.changeInterfaceLanguage("en")
            state.changeTwoWay(false)
            state.chooseLanguage("en", true)
            state.chooseLanguage("ru", false)
            state.selectTranslation("vox")
        }
        fun report(line: String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\n$line\n") })
        fun toggleImages(enable: Boolean) {
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.history").performScrollTo().performClick()
            ui.onNodeWithTag("settings.recordText").performScrollTo().assertIsOff()
            val images = ui.onNodeWithTag("history.recordImages").performScrollTo()
            if (enable) images.assertIsOff().performClick().assertIsOn()
            else images.assertIsOn().performClick().assertIsOff()
            ui.onNodeWithTag("sheet.close").performClick()
        }
        fun load(source: File) {
            ui.onNodeWithTag("mode.camera").performClick()
            ui.runOnIdle { state.loadImage(Uri.fromFile(source)) }
            ui.waitUntil(60_000) { !state.busy }
            ui.runOnIdle {
                assertNull(state.error)
                assertEquals(6, state.translatedBlocks.size)
            }
            ui.onNodeWithTag("camera.close").performClick()
        }
        val original = inst.context.assets.open("kat-columns.png").use { it.readBytes() }
        val source = File.createTempFile("history-source-", ".png", context.cacheDir)
        val other = File.createTempFile("history-other-", ".png", context.cacheDir)
        try {
            source.writeBytes(original)
            inst.context.assets.open("kat-columns-tilted.png").use { other.writeBytes(it.readBytes()) }
            ui.runOnIdle { state.setHistory(true) }
            load(other)
            val textOnly=ui.runOnIdle { state.history.single() }
            assertTrue(textOnly.original.isNotBlank() && textOnly.translated.isNotBlank())
            assertNull(textOnly.image);assertTrue(pngs().isEmpty())
            ui.runOnIdle { state.deleteHistory(textOnly.id);state.setHistory(false) }
            report("Text on, images off: text retained, no PNG")
            toggleImages(true)
            load(source)
            val entry = ui.runOnIdle { state.history.single() }
            assertEquals("camera", entry.kind)
            assertTrue(entry.original.isEmpty() && entry.translated.isEmpty())
            val image = requireNotNull(state.historyFile(entry.image))
            assertEquals(listOf(image), pngs())
            val pixels = image.readBytes()
            assertTrue(pixels.isNotEmpty() && !pixels.contentEquals(original))
            report("Images on, text off: one translated PNG, no source or translation text")
            toggleImages(false)
            load(other)
            assertEquals(listOf(entry), ui.runOnIdle { state.history })
            assertEquals(listOf(image), pngs())
            assertArrayEquals(pixels, image.readBytes())
            report("Images off: no new entry, existing PNG unchanged")
            ui.onNodeWithTag("toolbar.history").performClick()
            val delete = ui.onNodeWithTag("history.delete.${entry.id}")
            delete.performScrollTo().performClick()
            ui.onNodeWithText("Cancel").performClick()
            assertArrayEquals(pixels, image.readBytes())
            delete.performScrollTo().performClick()
            ui.onNodeWithText("Delete").performClick()
            ui.onNodeWithText("No history yet").assertIsDisplayed()
            assertTrue(ui.runOnIdle { state.history.isEmpty() })
            assertTrue(pngs().isEmpty())
            assertArrayEquals(original, source.readBytes())
            assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
            report("Cancel retained the entry, Delete removed its PNG, picker input unchanged")
        } finally {
            source.delete()
            other.delete()
        }
    }
}
