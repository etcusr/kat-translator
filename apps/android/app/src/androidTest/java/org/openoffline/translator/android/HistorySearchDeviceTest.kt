package org.openoffline.translator.android

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.util.UUID

/** This fixture only runs in an empty, opted-in acceptance install. */
class HistorySearchDeviceTest {
    private val ui = createEmptyComposeRule()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun findsWordsAcrossBothSidesAndExpandsTheWholeTranscript() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        assumeTrue(app.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("generatedHistory") == "1")
        val prefs = app.getSharedPreferences("kat", 0)
        val previous = prefs.getString("history", null)
        check(previous == null || previous == "[]")
        val id = UUID.randomUUID().toString()
        val second = UUID.randomUUID().toString()
        val source = "До станции ".repeat(45) + "метро"
        val target = "Follow the road ".repeat(32) + "to the subway"
        fun row(key: String, ru: String, en: String) = JSONObject().put("id", key).put("original", ru)
            .put("translated", en).put("source", "ru").put("target", "en").put("time", System.currentTimeMillis())
        val rows = JSONArray().put(row(second, "Завтра", "Tomorrow")).put(row(id, source, target))
        fun await(tag: String) = ui.waitUntil(10_000) { ui.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }
        try {
            check(prefs.edit().putString("history", rows.toString()).commit())
            ActivityScenario.launch(MainActivity::class.java).use {
                await("toolbar.history")
                ui.onNodeWithTag("toolbar.history").performClick()
                await("history.search")
                val field = ui.onNodeWithTag("history.search")
                field.performTextReplacement("МЕТРО subway")
                ui.waitUntil(10_000) {
                    ui.onAllNodesWithText("метро", substring = true).fetchSemanticsNodes().isNotEmpty()
                }
                ui.onNodeWithTag("history.original.$id").assertTextContains("метро", substring = true)
                ui.onNodeWithTag("history.translation.$id").assertTextContains("subway", substring = true)
                ui.onNodeWithTag("history.original.$second").assertDoesNotExist()
                ui.onNodeWithTag("history.expand.$id").performScrollTo().performClick()
                ui.onNodeWithTag("history.original.$id").assertTextEquals(source)
                ui.onNodeWithTag("history.translation.$id").assertTextEquals(target)
                field.performTextReplacement("no_such_record")
                await("history.empty")
                ui.onNodeWithTag("history.original.$id").assertDoesNotExist()
                ui.onNodeWithTag("history.search.clear").performClick()
                await("history.original.$second")
                ui.onNodeWithTag("history.original.$second").assertTextEquals("Завтра")
            }
        } finally {
            check(prefs.edit().putString("history", previous).commit())
        }
    }
}
