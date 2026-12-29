package org.openoffline.translator.android

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** User-visible controls, independent workspace state and persisted settings.
 * No inference, network, package deletion or history clearing is performed. */
@RunWith(AndroidJUnit4::class)
class ProductInteractionTest {
    val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)
    private fun state(): TranslatorState = ViewModelProvider(ui.activity)[TranslatorState::class.java]
    private fun waitFor(tag: String) {
        ui.waitUntil(5_000) { ui.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }
    }

    @Test fun textReaderClearAndWorkspaceIsolationSurviveRecreation() {
        ui.onNodeWithTag("mode.text").performClick()
        ui.onNodeWithTag("text.source.input").performTextReplacement("Original 👋 — 15:30")
        ui.onNodeWithTag("text.source.expand").performScrollTo().performClick()
        waitFor("reader.text")
        ui.onNodeWithTag("reader.text").assertTextEquals("Original 👋 — 15:30")
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("mode.voice").performClick()
        ui.runOnIdle { assertEquals("Voice must not inherit the text draft", "", state().input) }
        ui.onNodeWithTag("mode.text").performClick()
        ui.activityRule.scenario.recreate()
        ui.onNodeWithTag("text.source.input").performScrollTo().assertTextEquals("Original 👋 — 15:30")
        ui.onNodeWithTag("text.clear.source").performScrollTo().performClick()
        ui.onNodeWithTag("text.source.input").assertTextEquals("")
        ui.onNodeWithTag("text.source.expand").assertIsNotEnabled()
        ui.onNodeWithTag("text.copy.source").assertIsNotEnabled()
        ui.onNodeWithTag("text.share.source").assertIsNotEnabled()
    }

    @Test fun expandingAPrivateDraftDoesNotSaveItsContentsInTheActivityBundle() {
        val draft = "unsaved-synthetic-sample-91842"
        ui.onNodeWithTag("mode.text").performClick()
        ui.runOnIdle { state().setHistory(false) }
        ui.onNodeWithTag("text.source.input").performTextReplacement(draft)
        ui.onNodeWithTag("text.source.expand").performScrollTo().performClick()
        ui.onNodeWithTag("reader.text").assertTextEquals(draft)
        val bytes = ui.runOnIdle {
            val bundle = android.os.Bundle()
            androidx.test.platform.app.InstrumentationRegistry.getInstrumentation()
                .callActivityOnSaveInstanceState(ui.activity, bundle)
            val parcel = android.os.Parcel.obtain()
            try {
                parcel.writeBundle(bundle)
                parcel.marshall()
            } finally { parcel.recycle() }
        }
        for (encoding in listOf(Charsets.UTF_8, Charsets.UTF_16LE)) {
            assertFalse("The reader must not put a private draft in saved state",
                bytes.toString(Charsets.ISO_8859_1).contains(draft.toByteArray(encoding).toString(Charsets.ISO_8859_1)))
        }
        ui.activityRule.scenario.recreate()
        ui.onNodeWithTag("reader.text").assertTextEquals(draft)
    }

    @Test fun voiceSearchDoesNotChangeSelectionOrOfferABulkDownloadWhileFiltered() {
        val prior=ui.runOnIdle { state().selectedVoice("ru") }
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.voices").performScrollTo().performClick()
        ui.onNodeWithTag("voices.search").performTextReplacement("русский")
        ui.onNodeWithTag("voices.language.ru").assertIsDisplayed()
        ui.onNodeWithTag("voices.downloadAll").assertDoesNotExist()
        ui.onNodeWithTag("voices.search").performTextReplacement("no-such-language")
        ui.onNodeWithTag("voices.language.ru").assertDoesNotExist()
        ui.onNodeWithTag("voices.search.clear").performClick()
        ui.onNodeWithTag("voices.coverage").assertIsDisplayed()
        ui.runOnIdle { assertEquals(prior,state().selectedVoice("ru")) }
    }

    @Test fun exactCodeAndAutomaticDetectionAreVisibleWhileSearching() {
        ui.onNodeWithTag("mode.text").performClick()
        ui.onNodeWithTag("language.source").performScrollTo().performClick()
        val search = ui.onNodeWithTag("language.search")
        search.performTextReplacement("de")
        ui.onNodeWithTag("language.row.de").assertIsDisplayed()
        search.performTextReplacement("en_US")
        ui.onNodeWithTag("language.row.en").assertIsDisplayed()
        search.performTextReplacement("auto")
        ui.onNodeWithTag("language.row.auto").assertIsDisplayed()
        ui.onNodeWithTag("sheet.close").performClick()
    }

    @Test fun clearingLanguageSearchKeepsThePickerAndCurrentChoice() {
        ui.waitUntil(60_000) { ui.onAllNodesWithTag("mode.text").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("mode.text").performClick()
        val before = ui.runOnIdle { state().target }
        ui.onNodeWithTag("language.target").performScrollTo().performClick()
        val search = ui.onNodeWithTag("language.search")
        search.performTextReplacement("no-such-language")
        ui.onNodeWithTag("language.search.clear").assertIsDisplayed().performClick()
        // A keyboard can leave composing annotations on an empty field. Check the actual draft.
        assertEquals("", search.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.EditableText].text)
        ui.onNodeWithTag("language.search.clear").assertDoesNotExist()
        ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.row.ja"))
        ui.onNodeWithTag("language.row.ja").assertIsDisplayed()
        ui.runOnIdle { assertEquals(before, state().target) }
    }

    @Test fun languageSearchSelectionAndFavoriteAreRestoredWhenReopened() {
        var source = ""; var target = ""; var favorite = false
        ui.runOnIdle { source=state().source;target=state().target;favorite="ja" in state().favorites;state().selectTranslation("index") }
        try {
            ui.onNodeWithTag("mode.text").performClick()
            ui.onNodeWithTag("language.target").performScrollTo().performClick()
            waitFor("language.search")
            ui.onNodeWithTag("language.search").performTextInput("ja")
            ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.row.ja"))
            ui.onNodeWithTag("language.row.ja").assertExists()
            ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.favorite.ja"))
            ui.onNodeWithTag("language.favorite.ja").assertIsDisplayed().performClick()
            ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.row.ja"))
            ui.onNodeWithTag("language.row.ja").performClick()
            ui.runOnIdle {
                assertEquals("ja",state().target)
                assertEquals(!favorite,"ja" in state().favorites)
            }
            ui.activityRule.scenario.recreate()
            ui.onNodeWithTag("language.target").performScrollTo().performClick()
            waitFor("language.search")
            ui.onNodeWithTag("language.search").performTextInput("ja")
            ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.row.ja"))
            ui.onNodeWithTag("language.row.ja").assertExists()
            ui.runOnIdle { assertEquals(!favorite,"ja" in state().favorites) }
            ui.onNodeWithTag("sheet.close").performClick()
        } finally {
            ui.runOnIdle {
                if(("ja" in state().favorites)!=favorite)state().toggleFavorite("ja")
                state().chooseLanguage(source,true);state().chooseLanguage(target,false)
            }
        }
    }

    @Test fun historySwitchPersistsAndCancellingClearKeepsHistory() {
        var enabled = true; var ids = emptyList<String>()
        ui.runOnIdle { enabled=state().recordHistory;ids=state().history.map { it.id } }
        try {
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.history").performScrollTo().performClick()
            waitFor("settings.recordText")
            ui.onNodeWithTag("settings.recordText").performScrollTo().performClick()
            ui.runOnIdle { assertEquals(!enabled,state().recordHistory) }
            ui.onNodeWithTag("sheet.close").performClick()
            ui.activityRule.scenario.recreate()
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.history").performScrollTo().performClick()
            waitFor("settings.recordText")
            ui.onNodeWithTag("settings.recordText").performScrollTo().let {
                if(enabled)it.assertIsOff() else it.assertIsOn()
            }
            ui.onNodeWithTag("settings.clearHistory").performScrollTo().performClick()
            // Back dismisses the destructive confirmation without clearing any records.
            androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().uiAutomation
                .performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
            ui.waitForIdle()
            ui.runOnIdle { assertEquals(ids,state().history.map { it.id }) }
        } finally { ui.runOnIdle { state().setHistory(enabled) } }
    }
}
