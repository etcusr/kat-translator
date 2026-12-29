package org.openoffline.translator.android

import android.app.Application
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.util.UUID

/** Explicit opt-in on a fresh isolated installation. No existing rows or files are replaced. */
class HistoryArchiveDeviceTest {
    @get:org.junit.Rule val environment = UiTestEnvironment.wrap()

    @Test fun skippedBadRowDoesNotLoseValidAttachmentsOrDeleteForeignFiles() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val app = inst.targetContext.applicationContext as Application
        val prefs = app.getSharedPreferences("kat", 0)
        assumeTrue(app.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("generatedHistory") == "1")
        val previous = prefs.getString("history", null)
        check(previous == null || previous == "[]")
        val archive = File(app.filesDir, "history").apply { mkdirs() }
        check(archive.list()!!.isEmpty())
        val id = UUID.randomUUID().toString()
        val saved = File(archive, "$id.wav")
        val unrelated = File(archive, "other.png")
        val store = ViewModelStore()
        try {
            saved.writeText("audio placeholder")
            unrelated.writeText("not owned")
            val now = System.currentTimeMillis()
            fun row(text: String) = JSONObject().put("id", id).put("original", text).put("target", "en")
                .put("time", now).put("originalAudio", saved.name).put("image", unrelated.name)
            val rows = JSONArray().put(row("one")).put("bad record").put(row("two"))
            check(prefs.edit().putString("history", rows.toString()).commit())
            inst.runOnMainSync {
                val state = ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory(app))[TranslatorState::class.java]
                assertEquals(listOf("one", "two"), state.history.map { it.original })
                assertEquals(2, state.history.map { it.id }.distinct().size)
                assertEquals(saved.name, state.history.first().originalAudio)
                assertNull(state.history.last().originalAudio)
                assertTrue(state.history.all { it.image == null })
                state.setRetention(1, 0, 0, 0, 0, 0, true)
                assertEquals("one", state.history.single().original)
                assertEquals("audio placeholder", saved.readText())
                state.clearHistory()
                assertFalse(saved.exists())
                assertEquals("not owned", unrelated.readText())
            }
        } finally {
            inst.runOnMainSync { store.clear() }
            prefs.edit().putString("history", previous).commit()
            saved.delete()
            unrelated.delete()
        }
    }
}
