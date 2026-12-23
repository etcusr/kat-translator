package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.core.content.FileProvider
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Explicit fixture on a disposable emulator. Only the entry created here may be aged. */
class PhotoHistoryAgeTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val ui = createEmptyComposeRule()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun expiredPartsStayRemovedWhenTheRetentionWindowIsExtended() {
        assumeTrue(Build.HARDWARE == "ranchu" && context.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticHistory") == "1")
        val prefs = context.getSharedPreferences("kat", 0)
        val archive = File(context.filesDir, "history")
        fun rows() = JSONArray(prefs.getString("history", "[]"))
        assertTrue(rows().length() == 0 && archive.listFiles()?.isEmpty() == true &&
            !prefs.getBoolean("historyRecordText", true) && !prefs.getBoolean("historyRecordImages", true))
        fun report(line: String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\n$line\n") })
        fun launch(check: (TranslatorState) -> Unit) {
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                lateinit var state: TranslatorState
                scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
                ui.waitUntil(30_000) { state.packages.restored.value && !state.busy }
                assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
                check(state)
            }
        }

        val bytes = inst.context.assets.open("kat-columns.png").use { it.readBytes() }
        val folder = File(context.cacheDir, "camera").apply { mkdirs() }
        val source = File.createTempFile("synthetic-age-", ".png", folder)
        val uri = FileProvider.getUriForFile(context, context.packageName + ".files", source)
        fun checkSource() = assertArrayEquals(bytes, context.contentResolver.openInputStream(uri)!!.use { it.readBytes() })
        var owned: TranslationEntry? = null
        try {
            source.writeBytes(bytes)
            launch { state ->
                assertTrue(ui.runOnIdle { state.history.isEmpty() && !state.needsFirstSetup &&
                    state.installed && state.planMode == PlanMode.OFFLINE })
                ui.runOnIdle {
                    state.setHistory(true)
                    state.changeRecordImages(true)
                    state.changeTwoWay(false)
                    state.chooseLanguage("en", true)
                    state.chooseLanguage("ru", false)
                    state.selectTranslation("vox")
                    state.mode = "camera"
                    state.loadImage(uri)
                }
                ui.waitUntil(60_000) { !state.busy }
                ui.runOnIdle {
                    assertNull(state.error)
                    owned = state.history.single()
                    assertTrue(owned!!.original.isNotEmpty() && owned!!.translated.isNotEmpty())
                }
            }
            val entry = requireNotNull(owned)
            val savedImage = File(archive, requireNotNull(entry.image))
            assertTrue(savedImage.isFile && !savedImage.readBytes().contentEquals(bytes))
            val saved = rows()
            assertEquals(1, saved.length())
            assertEquals(entry.id, saved.getJSONObject(0).getString("id"))
            // Change only the test row's date. Device time and the source file stay untouched.
            saved.getJSONObject(0).put("time", entry.time - 2 * 86_400_000L)
            assertTrue(prefs.edit().putString("history", saved.toString())
                .putInt("historyDays", 1).putInt("imageDays", 3).commit())
            launch { state ->
                val row = ui.runOnIdle { state.history.single() }
                assertTrue(row.original.isEmpty() && row.translated.isEmpty())
                assertEquals(entry.image, row.image)
                assertTrue(savedImage.isFile)
                checkSource()
                val stored = rows().getJSONObject(0)
                val cleared = stored.getString("original").isEmpty() && stored.getString("translated").isEmpty()
                report("Two-day fixture, text limit 1, image limit 3. Text absent in memory, absent from saved row=$cleared")
                assertTrue("Expired text still present in saved history", cleared)
            }
            assertTrue(prefs.edit().putInt("historyDays", 0).putInt("imageDays", 1).commit())
            launch { state ->
                assertTrue(ui.runOnIdle { state.history.isEmpty() })
                assertEquals(0, rows().length())
                assertFalse(savedImage.exists())
                checkSource()
                report("Unlimited text, image limit 1. Text did not reappear. Private PNG removed, provider bytes intact")
            }
        } finally {
            // Restore only the known synthetic fixture on an earlier build that fails the assertion.
            owned?.let { entry ->
                val remaining = rows()
                if (remaining.length() == 1 && remaining.getJSONObject(0).getString("id") == entry.id) {
                    entry.image?.takeIf { it == entry.id + ".png" }?.let { File(archive, it).delete() }
                    prefs.edit().putString("history", "[]").commit()
                }
            }
            source.delete()
        }
    }
}
