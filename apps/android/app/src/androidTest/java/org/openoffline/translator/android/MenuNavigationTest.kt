package org.openoffline.translator.android

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.text.TextLayoutResult
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import android.graphics.Bitmap
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.PackageCatalog

@RunWith(AndroidJUnit4::class)
class MenuNavigationTest {
    val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun equivalentLanguageListsUseTheSameReadableTitleSize() {
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.runOnIdle { state.changeInterfaceLanguage("en") }
        ui.waitUntil(30_000) { state.packages.restored.value && !state.busy && ui.onAllNodesWithTag("mode.text").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("mode.text").performClick()
        ui.waitUntil(10_000) { ui.onAllNodesWithTag("language.target").fetchSemanticsNodes().isNotEmpty() }
        fun titleSize(row: String): androidx.compose.ui.unit.TextUnit {
            val layouts = mutableListOf<TextLayoutResult>()
            ui.onNodeWithTag("$row.title", useUnmergedTree = true).assertTextEquals("Japanese")
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val result = layouts.single()
            assertEquals("Primary language name must not be truncated", false, result.multiParagraph.didExceedMaxLines)
            return result.layoutInput.style.fontSize
        }
        ui.onNodeWithTag("language.target").performScrollTo().performClick()
        ui.onNodeWithTag("language.search").performTextReplacement("Japanese")
        ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.row.ja"))
        val picker = titleSize("language.row.ja")
        ui.onNodeWithTag("sheet.close").performClick()
        ui.openModels()
        val info = "model.info.${PackageCatalog.INDEX_ID}"
        ui.onNodeWithTag("models.list").performScrollToNode(hasTestTag(info))
        ui.onNodeWithTag(info).performClick()
        ui.onNodeWithTag("model.details.list").performScrollToNode(hasTestTag("model.languages.open"))
        ui.onNodeWithTag("model.languages.open").performClick()
        val titleLayouts = mutableListOf<TextLayoutResult>()
        ui.onNodeWithTag("sheet.title").assertTextEquals("Available languages")
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(titleLayouts) }
        val title = titleLayouts.single()
        assertEquals(false, title.multiParagraph.didExceedMaxLines)
        val header = "Available languages"
        for (line in 1 until title.lineCount) {
            val offset = title.getLineStart(line)
            assertEquals("Header must not split a word", true, header[offset - 1].isWhitespace() || header[offset].isWhitespace())
        }
        val search = ui.onNodeWithTag("model.languages.search")
        search.assertIsDisplayed().performTextReplacement("Japanese")
        ui.waitUntil(10_000) { ui.onAllNodesWithTag("model.languages.row.ja").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("model.languages.row.ja").assertIsDisplayed()
        search.assertIsDisplayed()
        assertEquals(KatType.languageRowTitle, picker)
        assertEquals(picker, titleSize("model.languages.row.ja"))
        val inst = InstrumentationRegistry.getInstrumentation()
        val bitmap = checkNotNull(inst.uiAutomation.takeScreenshot())
        try { File(inst.targetContext.getExternalFilesDir(null), "typography-after.png").outputStream()
            .use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) } }
        finally { bitmap.recycle() }
        ui.onNodeWithTag("sheet.close").performClick()
    }

    @Test fun nestedDoneReturnsToThePresentingScreenAndPreservesSelectedModel() {
        var model=""
        ui.runOnIdle { model=ViewModelProvider(ui.activity)[TranslatorState::class.java].translationModel }
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.speech").performScrollTo().performClick()
        ui.onNodeWithTag("settings.recognition.models").performScrollTo().performClick()
        ui.onNodeWithTag("models.list").assertIsDisplayed()
        ui.onNodeWithTag("models.speech").assertIsDisplayed()
        ui.onNodeWithTag("models.languageSetup").assertDoesNotExist()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("settings.recognition.models").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("sheet.close").performClick()

        ui.openModels()
        ui.onNodeWithTag("models.languageSetup").assertIsDisplayed()
        ui.onNodeWithTag("sheet.back").performClick()
        ui.onNodeWithTag("settings.open.models").assertIsDisplayed().performClick()
        ui.onNodeWithTag("models.list").performScrollToNode(hasTestTag("settings.help.models"))
        ui.onNodeWithTag("settings.notes.models").assertDoesNotExist()
        ui.onNodeWithTag("settings.help.models").performClick()
        ui.onNodeWithTag("settings.notes.models").assertExists()
        ui.onNodeWithTag("settings.help.models").performClick()
        val info="model.info.${PackageCatalog.INDEX_ID}"
        ui.onNodeWithTag("models.list").performScrollToNode(hasTestTag(info))
        ui.onNodeWithTag(info).performClick()
        ui.onNodeWithTag("model.languages.open").performScrollTo().performClick()
        ui.onNodeWithTag("model.languages.count").assertTextContains("150",substring=true)
        ui.onNodeWithTag("model.languages.search").performTextInput("Japanese")
        ui.onNodeWithTag("model.languages.row.ja").assertExists()
        ui.onNodeWithTag("sheet.back").performClick()
        ui.onNodeWithTag("model.languages.open").assertExists()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("models.list").assertIsDisplayed()
        ui.onNodeWithTag("models.list").performScrollToNode(hasTestTag("models.languageSetup"))
        ui.onNodeWithTag("models.languageSetup").performClick()
        ui.onNodeWithTag("setup.search.primary").assertExists()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("models.list").assertIsDisplayed()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("sheet.container").assertDoesNotExist()
        ui.runOnIdle { assertEquals(model,ViewModelProvider(ui.activity)[TranslatorState::class.java].translationModel) }
    }
}
