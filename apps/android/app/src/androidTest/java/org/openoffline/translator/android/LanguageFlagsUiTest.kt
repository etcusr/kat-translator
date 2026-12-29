package org.openoffline.translator.android

import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Real language cards, picker and quick setup; offline acceptance only, no downloads or microphone. */
@RunWith(AndroidJUnit4::class)
class LanguageFlagsUiTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    private val inst=InstrumentationRegistry.getInstrumentation()
    private fun state()=ViewModelProvider(ui.activity)[TranslatorState::class.java]

    private fun ready() {
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") &&
            android.os.Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("languageFlagsUi")=="1")
        ui.waitUntil(60_000) { state().packages.restored.value && !state().busy && !state().probing }
        ui.runOnIdle {
            assertEquals(PlanMode.OFFLINE,state().planMode)
            state().changeAutomaticLoad(false)
            state().changeInterfaceLanguage("en")
            state().mode="text"
            state().chooseLanguage("vi",true)
            state().chooseLanguage("ru",false)
        }
        ui.waitUntil(30_000) { ui.onAllNodesWithTag("language.source").fetchSemanticsNodes().size==1 }
    }

    private fun visible(tag:String):SemanticsNodeInteraction {
        val n=ui.onNodeWithTag(tag,useUnmergedTree=true)
        if(!n.isDisplayed())n.performScrollTo()
        return n.assertIsDisplayed()
    }

    private fun hideSearchKeyboard() {
        ui.runOnIdle {
            WindowCompat.getInsetsController(ui.activity.window,ui.activity.window.decorView)
                .hide(WindowInsetsCompat.Type.ime())
        }
        ui.waitForIdle()
    }

    private fun flag(tag:String,expected:String,color:Boolean) {
        val node=visible(tag)
            .assert(SemanticsMatcher.expectValue(LanguageFlagSymbol,expected))
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.Text))
        // Verify actual rendered glyph pixels, not just a Unicode semantics string.
        if(color) {
            // The IME and LazyColumn may still be moving after a search. Wait for
            // the actual colored glyph to be on-screen rather than accepting a zero-pixel
            // screenshot from a transient frame.
            ui.waitUntil(8_000) {
                val image=node.captureToImage()
                val pixels=image.toPixelMap()
                var chromatic=0
                for(y in 0 until image.height)for(x in 0 until image.width) {
                    val p=pixels[x,y]
                    if(maxOf(p.red,p.green,p.blue)-minOf(p.red,p.green,p.blue)>.25f &&
                        maxOf(p.red,p.green,p.blue)>.4f)chromatic++
                }
                chromatic>3
            }
        }
    }

    private fun card(side:String,id:String,locale:String,fullLayout:Boolean=true) {
        val tag="language.$side"
        val expected=if(id=="auto")UiStrings.text("Авто","Auto",locale) else
            TranslationLanguages.byId.getValue(id).let { UiStrings.languageName(id,it.russian,it.english,locale) }
        visible(tag)
        ui.onNodeWithTag(tag).assertHasClickAction().assertTextContains(expected)
        val title=visible("$tag.title").assertTextEquals(expected)
        val layouts=mutableListOf<TextLayoutResult>()
        title.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val l=layouts.single()
        if(fullLayout) {
            assertFalse("Truncated language title $expected",l.multiParagraph.didExceedMaxLines)
            for(i in 0 until l.lineCount) {
                assertTrue("Clipped title $expected",l.getLineRight(i)-l.getLineLeft(i)<=l.size.width+1f)
            }
        }
        val symbol=languageFlagSymbol(id)
        flag("$tag.flag",symbol,symbol!="◎")
    }

    private fun pair(source:String,target:String,locale:String) {
        card("source",source,locale)
        card("target",target,locale)
    }

    @Test fun chosenFlagsRemainVisibleInAllModesAndLocales() {
        ready()
        for(locale in listOf("en","ru","es","tr")) {
            ui.runOnIdle { state().changeInterfaceLanguage(locale) }
            ui.onNodeWithTag("mode.text").performClick()
            pair("vi","ru",locale)
            visible("language.swap").performClick()
            pair("ru","vi",locale)
            visible("language.swap").performClick()
            pair("vi","ru",locale)
            ui.onNodeWithTag("mode.voice").performClick()
            pair("vi","ru",locale)
            ui.onNodeWithTag("mode.camera").performClick()
            pair("vi","ru",locale)
            visible("camera.close").performClick()
        }
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nLANGUAGE_FLAGS_ALL_MODES_LOCALES_PASS\n") })
    }

    @Test fun extremeTextScaleKeepsFlagsAndFullAccessibleNames() {
        ready()
        assumeTrue(InstrumentationRegistry.getArguments().getString("extremeLanguageFlags")=="1")
        for(locale in listOf("en","ru","es","tr")) {
            ui.runOnIdle { state().changeInterfaceLanguage(locale) }
            for(mode in listOf("text","voice","camera")) {
                ui.onNodeWithTag("mode.$mode").performClick()
                card("source","vi",locale,fullLayout=false)
                card("target","ru",locale,fullLayout=false)
                if(mode=="camera")visible("camera.close").performClick()
            }
        }
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nLANGUAGE_FLAGS_EXTREME_SCALE_PASS\n") })
    }

    @Test fun pickerSwapAutoAndSetupKeepNamesAndFlags() {
        ready()
        val saved = ui.runOnIdle { state().languageSetup }
        visible("language.source").performClick()
        visible("language.search").performTextReplacement("English")
        hideSearchKeyboard()
        val picker=ui.onNodeWithTag("language.list")
        picker.performScrollToNode(hasTestTag("language.row.en"))
        flag("language.row.en.flag","🇬🇧",true)
        ui.onNodeWithTag("language.row.en").performClick()
        pair("en","ru","en")
        visible("language.swap").performClick()
        pair("ru","en","en")

        visible("language.source").performClick()
        picker.performScrollToNode(hasTestTag("language.row.auto"))
        ui.onNodeWithTag("language.row.auto").performClick()
        pair("auto","en","en")
        ui.runOnIdle { assertEquals("auto",state().source) }
        ui.onNodeWithTag("mode.voice").performClick()
        pair("ru","en","en") // non-text modes use the last selected manual language
        ui.onNodeWithTag("mode.text").performClick()
        pair("auto","en","en")

        visible("language.source").performClick()
        visible("language.search").performTextReplacement("Arabic")
        hideSearchKeyboard()
        picker.performScrollToNode(hasTestTag("language.row.ar"))
        flag("language.row.ar.flag","🌐",true)
        ui.onNodeWithTag("language.row.ar").performClick()
        pair("ar","en","en") // catalog deliberately has no single national flag for Arabic
        assertEquals("◎",languageFlagSymbol("unknown-language"))

        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.setup").performScrollTo().performClick()
        ui.runOnIdle { assertEquals(saved, state().languageSetup) }
        visible("setup.search.primary").performTextReplacement("English")
        hideSearchKeyboard()
        ui.onNodeWithTag("setup.primary.en").performScrollTo().assertIsDisplayed()
        flag("setup.primary.en.flag","🇬🇧",true)
        if (saved.primaryId == "en") ui.onNodeWithTag("setup.primary.en").assertIsNotEnabled()
        else ui.onNodeWithTag("setup.primary.en").performClick()
        val target = if ("es" !in saved.primaryIds) "es" else TranslationLanguages.choices(false)
            .first { it.id != "en" && it.id !in saved.primaryIds && languageFlagSymbol(it.id) != "◎" }.id
        val targetTag = "setup.target.$target"
        visible("setup.search.targets").performTextReplacement(target)
        hideSearchKeyboard()
        ui.onNodeWithTag(targetTag).performScrollTo().assertIsDisplayed()
        flag("$targetTag.flag",languageFlagSymbol(target),true)
        ui.onNodeWithTag(targetTag).performClick()
        flag("$targetTag.flag",languageFlagSymbol(target),true)
        // Close draft without triggering any downloads.
        ui.onNodeWithTag("sheet.close").performClick()
        ui.runOnIdle { assertEquals(saved, state().languageSetup) }
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nLANGUAGE_FLAGS_PICKER_AUTO_SETUP_PASS\n") })
    }
}
