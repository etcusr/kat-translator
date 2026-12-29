package org.openoffline.translator.android

import android.content.ClipData
import android.content.ClipboardManager
import android.os.Build
import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.android.packages.DownloadAccess
import org.openoffline.translator.android.packages.DownloadNetworkState
import java.util.Locale

class PronunciationPracticeTest {
    private val inst=InstrumentationRegistry.getInstrumentation()
    private val context=inst.targetContext
    private val ui=createEmptyComposeRule()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)

    @Test fun chineseAndVietnameseGuidesRetainTones() {
        val zh=PracticeGuide.reading(context,"你好","zh")
        assertEquals("nǐ hǎo",zh.latin)
        assertEquals("ни хао",zh.cyrillic)
        val vi=PracticeGuide.reading(context,"Xin chào bạn","vi")
        assertEquals("Xin chào bạn",vi.latin)
        assertEquals("син чао бан",vi.cyrillic)
        assertNull(PracticeGuide.reading(context,"東京","ja").latin)
    }

    @Test fun wordRangesAndPagesPreserveTheOriginal() {
        val phrase="Gate A320, Cafe\u0301! 𐐀."
        assertEquals(listOf("Gate","A320","Cafe\u0301","𐐀"),pronunciationWords(phrase,"en").map { phrase.substring(it) })
        val long=(phrase+" 👩‍👩‍👧‍👦\n").repeat(100)
        val pages=pronunciationPages(long,"en")
        assertTrue(pages.size>1)
        assertEquals(long,pages.joinToString(""))
        assertTrue(pages.none { it.first().isLowSurrogate() || it.last().isHighSurrogate() ||
            it.startsWith('\u0301') || it.startsWith('\u200d') || it.endsWith('\u200d') })
    }

    @Test fun defaultVoiceCannotOverrideTheCatalogWritingSystem() {
        fun voice(tag:String)=Voice(tag,Locale.forLanguageTag(tag),400,200,false,emptySet())
        for((language,alternate) in listOf("sr" to "sr-Latn","uz" to "uz-Cyrl",
            "hi" to "hi-Latn","ur" to "ur-Latn","zh" to "zh-Hant")) {
            val local=voice(language)
            val wrong=voice(alternate)
            assertEquals(local,practiceVoice(setOf(local,wrong),language,wrong))
            assertNull(practiceVoice(setOf(wrong),language,wrong))
            assertEquals(wrong,practiceVoice(setOf(local,wrong),alternate,local))
        }
    }

    @Test fun offlineVoicePolicyAndOriginalThaiWordRanges() {
        val locale=Locale.forLanguageTag("th-TH")
        val local=Voice("local",locale,400,200,false,emptySet())
        val network=Voice("network",locale,500,100,true,emptySet())
        val absent=Voice("absent",locale,500,100,false,setOf(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED))
        val wrong=Voice("wrong",Locale.US,500,100,false,emptySet())
        assertEquals(local,practiceVoice(setOf(local,network,absent,wrong),"th",network))
        assertNull(practiceVoice(setOf(network,absent,wrong),"th",wrong))
        val phrase="ราคา 5,502 บาท"
        assertEquals(listOf(phrase),pronunciationPages(phrase,"th"))
        val ranges=pronunciationWords(phrase,"th")
        assertTrue(ranges.any { phrase.substring(it)=="บาท" })
        val long=(phrase+" 👩‍👩‍👧‍👦\n").repeat(100)
        val pages=pronunciationPages(long,"th")
        assertTrue(pages.size>1)
        assertEquals(long,pages.joinToString(""))
        assertTrue(pages.none { it.first().isLowSurrogate() || it.last().isHighSurrogate() })
        val guide=PracticeGuide.reading(context,phrase,"th")
        assertEquals("ra:→ kha:→ ha:↘ phan→ ha:↘ ro:y˥ so:ng↗ ba:t˩",guide.latin)
        assertTrue(guide.thaiTones)
        assertNotNull(guide.cyrillic)
    }

    @Test fun opensEnglishAndThaiFromActualKatResultAndLeavesResultUnchanged() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticPronunciation")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.onNodeWithTag("mode.text").performClick()
            val clip=context.getSystemService(ClipboardManager::class.java)
            val history=ui.runOnIdle {
                state.changeTwoWay(false);state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
                state.changeAutomaticSpeech(false)
                clip.setPrimaryClip(ClipData.newPlainText("fixture","keep original clipboard"))
                state.input="Synthetic original"
                state.output="Checking the voiceover of the translation."
                state.history.toList()
            }
            ui.onNodeWithTag("translation.pronunciation").performScrollTo().performClick()
            ui.waitUntil(30_000) { ui.onAllNodesWithTag("pronunciation.reading").fetchSemanticsNodes().isNotEmpty() }
            ui.onNodeWithTag("pronunciation.original").assertTextEquals("Checking the voiceover of the translation.")
            ui.onNodeWithTag("pronunciation.reading").assertTextEquals("tʃɛkɪŋ ðə vɔɪsoʊvɚ ʌv ðə tɹænzleɪʃən.")
            ui.onNodeWithTag("pronunciation.cyrillic").performScrollTo().performClick()
            ui.onNodeWithTag("pronunciation.reading").assertTextEquals("че́кинг зэ во́йсоувэр ав зэ трэнзлэ́йшэн.")
            ui.onNodeWithTag("sheet.close").performClick()
            ui.runOnIdle {
                assertEquals("Checking the voiceover of the translation.",state.output)
                assertEquals(history,state.history)
                assertEquals("keep original clipboard",clip.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString())
                state.chooseLanguage("th",false);state.output="ราคา 5,502 บาท"
            }
            ui.onNodeWithTag("text.target.expand").performScrollTo().performClick()
            ui.onNodeWithTag("translation.pronunciation").performScrollTo().performClick()
            ui.waitUntil(60_000) { ui.onAllNodesWithTag("pronunciation.reading").fetchSemanticsNodes().isNotEmpty() }
            ui.onNodeWithTag("pronunciation.original").assertTextEquals("ราคา 5,502 บาท")
            ui.onNodeWithTag("pronunciation.reading").assertTextEquals("ra:→ kha:→ ha:↘ phan→ ha:↘ ro:y˥ so:ng↗ ba:t˩")
            ui.onNodeWithTag("sheet.close").performClick()
            ui.onNodeWithTag("reader.text").assertTextEquals("ราคา 5,502 บาท")
            ui.onNodeWithTag("sheet.close").performClick()
            ui.runOnIdle {
                assertEquals("ราคา 5,502 บาท",state.output)
                assertEquals(history,state.history)
                assertEquals("keep original clipboard",clip.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString())
            }
        }
    }
}
