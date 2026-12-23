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
class VoxDecimalInputFlowTest {
    private val inst=InstrumentationRegistry.getInstrumentation()
    private val context=inst.targetContext
    private val ui=createEmptyComposeRule()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)

    @Test fun explicitChineseScaleKeepsOriginalAndCorrectValue() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticChineseScale")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertTrue(state.setupCompleted)
                state.changeTwoWay(false)
                state.chooseLanguage("zh",true)
                state.chooseLanguage("ru",false)
                state.selectTranslation("vox")
                state.setHistory(false);state.changeRecordAudio(false);state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            for(source in listOf("库存约有0.6万件。","合同金额为0.08亿元。","本月销售收入为0.42万元。","维修费用预计0.0012亿元。")) {
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                val previous=ui.runOnIdle { state.output }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
                ui.runOnIdle {
                    assertNull(state.error)
                    assertEquals(source,state.input)
                    val value=checkNotNull(VoxChineseScale.expected(source))
                    assertEquals(state.output,false,VoxChineseScale.mismatch(value,state.output))
                    inst.sendStatus(2,Bundle().apply { putString("stream","\nCHINESE_SCALE_FLOW_PASS expected="+value+" sourcePreserved=true actual="+state.output+"\n") })
                }
            }
        }
        for(permission in listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)) {
            assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        }
    }

    @Test fun explicitRussianCountKeepsOriginalAndCorrectValue() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticExactCount")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertTrue(state.setupCompleted)
                state.changeTwoWay(false)
                state.chooseLanguage("ru",true)
                state.chooseLanguage("en",false)
                state.selectTranslation("vox")
                state.setHistory(false);state.changeRecordAudio(false);state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            for(source in listOf("На складе тысяча двадцать три коробки.","Команда получила две тысячи пятнадцать баллов.","На складе две тысячи сорок две коробки.","В реестре тысяча сорок восемь заявок.")) {
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                val previous=ui.runOnIdle { state.output }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
                ui.runOnIdle {
                    assertNull(state.error)
                    assertEquals(source,state.input)
                    val value=checkNotNull(VoxExactCount.expected(source,"ru","en"))
                    assertEquals(state.output,false,VoxExactCount.mismatch(value,state.output,"en"))
                    inst.sendStatus(2,Bundle().apply { putString("stream","\nEXACT_COUNT_FLOW_PASS expected="+value+" sourcePreserved=true actual="+state.output+"\n") })
                }
            }
        }
        for(permission in listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)) {
            assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        }
    }

    @Test fun groupedDecimalKeepsOriginalAndCorrectValue() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticDecimal")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertTrue(state.setupCompleted)
                state.changeTwoWay(false)
                state.chooseLanguage("ru",true)
                state.chooseLanguage("en",false)
                state.selectTranslation("vox")
                state.setHistory(false);state.changeRecordAudio(false);state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            for ((source,expected) in listOf(
                "В баке 2 345,678 л." to "2345.678",
                "Масса станка 1 205,005 кг." to "1205.005",
                "Расстояние 4 012,345 м." to "4012.345",
                "Счёт после скидки — 9 876,543 EUR." to "9876.543"
            )) {
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                val previous=ui.runOnIdle { state.output }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
                ui.runOnIdle {
                    assertNull(state.error)
                    val numeric=Regex("""[0-9][0-9,.]*""").findAll(state.output).map {
                        it.value.trimEnd('.').replace(",","")
                    }.toList()
                    assertEquals(state.output,listOf(expected),numeric)
                    assertEquals(source,state.input)
                    inst.sendStatus(2,Bundle().apply { putString("stream","\nDECIMAL_FLOW_PASS expected=$expected sourcePreserved=true actual="+state.output+"\n") })
                }
            }
            ui.runOnIdle { state.swap() }
            val source="The tank contains 2,345.678 L."
            ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
            val previous=ui.runOnIdle { state.output }
            ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
            ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
            ui.runOnIdle {
                assertNull(state.error)
                assertEquals(source,state.input)
                assertTrue(state.output, listOf("2,345.678","2 345,678","2345,678","2345.678").any { state.output.contains(it) })
                inst.sendStatus(2,Bundle().apply { putString("stream","\nDECIMAL_REVERSE_PASS sourcePreserved=true actual="+state.output+"\n") })
            }
        }
        for (permission in listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)) {
            assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        }
    }
}
