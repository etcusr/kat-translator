package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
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

/** Real local Vox, source editing and ordinary Translate control on a disposable emulator. */
class VoxVietnameseStreetFlowTest {
    private val inst=InstrumentationRegistry.getInstrumentation()
    private val context=inst.targetContext
    private val ui=createEmptyComposeRule()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)

    @Test fun paragraphStructureAndClipboard() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticParagraph")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertTrue(state.setupCompleted)
                state.changeTwoWay(false)
                state.chooseLanguage("en",true)
                state.chooseLanguage("ru",false)
                state.selectTranslation("vox")
                state.setHistory(true);state.changeRecordAudio(false);state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            val source="The library opens at nine.\n\nThe library does not open on Sundays.\nTickets cost 12 dollars."
            val prior=ui.runOnIdle { state.history.size }
            ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
            ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
            ui.waitUntil(60_000) { !state.busy && state.output.contains("12") && state.history.size==prior+1 }
            val result=ui.runOnIdle {
                assertNull(state.error)
                assertEquals(source,state.input)
                val lines=state.output.split('\n')
                assertEquals(state.output,4,lines.size)
                assertEquals("",lines[1])
                assertTrue(state.output,lines[2].contains("не",true))
                assertTrue(state.output,lines[3].contains("12"))
                assertEquals(state.output,state.history.first().translated)
                state.output
            }
            ui.onNodeWithTag("text.translation.text").assertTextEquals(result)
            ui.onNodeWithTag("text.copy.target").performScrollTo().performClick()
            ui.runOnIdle {
                val clip=context.getSystemService(android.content.ClipboardManager::class.java).primaryClip
                assertEquals(result,clip?.getItemAt(0)?.coerceToText(context)?.toString())
            }
            inst.sendStatus(0,Bundle().apply { putString("stream","\nANDROID_VOX_PARAGRAPH_PASS 3 paragraphs, original/history/clipboard preserved\n") })
        }
    }

    @Test fun longNumberedParagraphsAndClipboard() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticNumberedParagraph")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        val source=java.io.File(context.filesDir,"numbered-zh.txt").readText()
        assertTrue(source.length>1000)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                state.changeTwoWay(false); state.chooseLanguage("zh",true); state.chooseLanguage("ru",false)
                state.selectTranslation("vox"); state.setHistory(true); state.changeRecordAudio(false); state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            val prior=ui.runOnIdle { state.history.size }
            ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
            ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
            ui.waitUntil(120_000) { !state.busy && state.output.contains("5212") && state.history.size==prior+1 }
            val result=ui.runOnIdle {
                assertNull(state.error)
                assertEquals(source,state.input)
                val blocks=state.output.split("\n\n")
                assertEquals(state.output,12,blocks.size)
                for ((i,block) in blocks.withIndex()) {
                    assertEquals(listOf((5201+i).toString()),Regex("(?<![0-9])52[0-9]{2}(?![0-9])").findAll(block).map { it.value }.toList())
                }
                assertEquals(state.output,state.history.first().translated)
                state.output
            }
            ui.onNodeWithTag("text.translation.text").assertTextEquals(result)
            ui.onNodeWithTag("text.copy.target").performScrollTo().performClick()
            ui.runOnIdle {
                val clip=context.getSystemService(android.content.ClipboardManager::class.java).primaryClip
                assertEquals(result,clip?.getItemAt(0)?.coerceToText(context)?.toString())
            }
            inst.sendStatus(0,Bundle().apply { putString("stream","\nANDROID_LONG_NUMBERED_PARAGRAPHS_PASS 12 paragraphs, original/history/clipboard exact\n") })
        }
    }

    @Test fun longDecimalAndClipboard() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticDecimal")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                state.changeTwoWay(false); state.chooseLanguage("en",true); state.chooseLanguage("ru",false)
                state.selectTranslation("vox"); state.setHistory(true); state.changeRecordAudio(false); state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            for (lang in listOf("en","ru")) {
                if(lang=="ru") ui.runOnIdle { state.swap() }
                val source=java.io.File(context.filesDir,"$lang-decimal.txt").readText()
                assertTrue(source.length>3000)
                val prior=ui.runOnIdle { state.history.size }
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(120_000) { !state.busy && state.output.isNotBlank() && state.history.size==prior+1 }
                val result=ui.runOnIdle {
                    assertNull(state.error)
                    assertEquals(source,state.input)
                    if(lang=="en") {
                        assertTrue(state.output,Regex("""123[,.]45\s*(?:евро|EUR)""",RegexOption.IGNORE_CASE).containsMatchIn(state.output))
                        assertEquals(state.output,2,Regex("""(?<!\d)780(?!\d)""").findAll(state.output).count())
                        for(mark in listOf("748","120","WH-4837","RT-9462","07:10","07:30")) assertTrue(mark,state.output.contains(mark))
                    } else {
                        assertTrue(state.output,Regex("""98[.,]76\s*mm""",RegexOption.IGNORE_CASE).containsMatchIn(state.output))
                        for(mark in listOf("LAB-2764","NOTE-6318","86,500","83,700","15,000")) assertTrue(mark,state.output.contains(mark))
                    }
                    assertEquals(state.output,state.history.first().translated)
                    state.output
                }
                ui.onNodeWithTag("text.translation.text").assertTextEquals(result)
                ui.onNodeWithTag("text.copy.target").performScrollTo().performClick()
                ui.runOnIdle {
                    val clip=context.getSystemService(android.content.ClipboardManager::class.java).primaryClip
                    assertEquals(result,clip?.getItemAt(0)?.coerceToText(context)?.toString())
                }
                java.io.File(context.filesDir,"$lang-decimal-result.txt").writeText(result)
                inst.sendStatus(0,Bundle().apply { putString("stream","\nANDROID_LONG_DECIMAL_PASS $lang original/history/clipboard exact\n") })
            }
        }
        for (permission in listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)) {
            assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        }
    }

    @Test fun vietnameseStreetKeepsOriginalAndSpelling() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticStreet")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        assertEquals("Đường Hoàng Diệu.", VoxVietnameseStreet.restore("Đường Hoàng Diowe.",
            "Аптека на улице Hoàng Diệu.", "ru", "vi"))
        assertEquals("Đường Hoàng Diowe.", VoxVietnameseStreet.restore("Đường Hoàng Diowe.",
            "Аптека на улице Hoàng Diệu, рядом с Hotel.", "ru", "vi"))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertTrue(state.setupCompleted)
                state.changeTwoWay(false)
                state.chooseLanguage("ru",true)
                state.chooseLanguage("vi",false)
                state.selectTranslation("vox")
                state.setHistory(false);state.changeRecordAudio(false);state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            for ((source,name) in listOf(
                "Идите по адресу: улица Hoàng Diệu, дом 45." to "Hoàng Diệu",
                "Аптека находится на улице Hoàng Diệu." to "Hoàng Diệu",
                "Идите по адресу: улица Trần Hưng Đạo, дом 29." to "Trần Hưng Đạo"
            )) {
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                val previous=ui.runOnIdle { state.output }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
                ui.runOnIdle {
                    assertNull(state.error)
                    assertTrue(state.output,state.output.contains(name))
                    assertEquals(source,state.input)
                }
                inst.sendStatus(0,Bundle().apply { putString("stream","\nSTREET_FLOW_PASS expected=$name sourcePreserved=true\n") })
            }
        }
        for (permission in listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)) {
            assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        }
    }
}
