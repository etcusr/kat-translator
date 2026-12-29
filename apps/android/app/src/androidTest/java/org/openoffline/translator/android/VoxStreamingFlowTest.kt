package org.openoffline.translator.android

import android.os.Bundle
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.PackageCatalog
import org.openoffline.translator.inference.VoxEngine

/** Isolated acceptance emulator only; no external account or audio. */
@RunWith(AndroidJUnit4::class)
class VoxStreamingFlowTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    private val inst=InstrumentationRegistry.getInstrumentation()
    private fun report(value:String)=inst.sendStatus(0,Bundle().apply { putString("stream","\n$value\n") })
    @Test fun autoUsesTheDetectedLanguageAndForgetsItOnEdit() {
        assumeTrue(android.os.Build.HARDWARE=="ranchu" && inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticVoxStreaming")=="1")
        val state=ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
        assumeTrue(state.packages.installedPath(PackageCatalog.INDEX_ID)==null)
        val russian="Поезд отправляется завтра в десять утра."
        ui.runOnIdle {
            assertEquals(PlanMode.OFFLINE,state.planMode)
            state.mode="text"
            state.changeTwoWay(false)
            state.changeAutomaticSpeech(false)
            state.setHistory(false)
            state.selectTranslation(AUTO_TRANSLATION)
            state.source="ru";state.target="en"
            state.chooseLanguage("fi",true)
            assertNull(state.resolvedPairModel)
            state.chooseLanguage("auto",true)
            assertEquals("vox",state.resolvedPairModel)
            state.input=russian
            state.translate()
        }
        ui.waitUntil(30_000) { !state.busy }
        ui.runOnIdle {
            assertEquals("ru",state.detectedSource)
            assertTrue(state.output.contains("train",ignoreCase=true))
            state.input="Juna lähtee huomenna aamulla kello kymmenen. Tulen asemalle hyvissä ajoin."
            state.translate()
        }
        ui.waitUntil(30_000) { !state.busy }
        ui.runOnIdle {
            assertEquals("fi",state.detectedSource)
            assertEquals("index",state.effectiveModel)
            assertEquals(listOf(PackageCatalog.INDEX_ID),state.missingPackage?.ids)
            state.mode="voice"
            assertNull(state.detectedSource)
            state.mode="text"
            assertEquals("fi",state.detectedSource)
            state.input=russian
            assertNull(state.detectedSource)
            assertNull(state.missingPackage)
            assertEquals("vox",state.resolvedPairModel)
        }
    }

    @Test fun nativeAndRealLongTextWorkspaceStreamWithoutChangingOutput() {
        assumeTrue(android.os.Build.HARDWARE=="ranchu" && inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticVoxStreaming")=="1")
        val state=ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
        val model=ui.runOnIdle { requireNotNull(state.packages.installedPath(PackageCatalog.VOX_ID)).path }
        val source="The village has a small train station near the garden. We want to visit the museum in the morning and return to the hotel after lunch. The restaurant beside the station serves local food and fresh tea. Please keep the original reservation and do not change the destination without asking us."
        val russian="Туристы приехали в небольшой город и решили остановиться рядом с вокзалом. Утром они посетят музей, а вечером вернутся в гостиницу. Пожалуйста, не меняйте адрес и не отменяйте бронирование без нашего согласия."
        val chinese="明天早上我们将在火车站见面，请保留原来的预订。酒店靠近城市中心，早餐包括在房费内。请不要更改地址。如果有变化，请提前联系前台。"
        val baseline=VoxEngine(model).use { engine ->
            var firstResult=""
            for((text,from,to) in listOf(Triple(source,"en","ru"),Triple(russian,"ru","en"),Triple(chinese,"zh","ru"))) {
                val base=checkNotNull(engine.translate(text,from,to)).text
                val seen=mutableListOf<String>()
                val start=SystemClock.elapsedRealtimeNanos()
                var first=0L
                val result=checkNotNull(engine.translateProvisional(text,from,to) {
                    if(seen.isEmpty())first=SystemClock.elapsedRealtimeNanos()-start
                    seen+=it;true
                }).text
                assertEquals(base,result)
                assertTrue("native callback required",seen.isNotEmpty())
                assertTrue(seen.all { result.startsWith(it) })
                report("VOX_NATIVE_STREAM_ANDROID $from-$to previews=${seen.size} first_ms=${first/1000000.0}")
                if(from=="en")firstResult=base
            }
            assertThrows(java.util.concurrent.CancellationException::class.java) {
                engine.translateProvisional(source,"en","ru") { false }
            }
            assertEquals(firstResult,checkNotNull(engine.translate(source,"en","ru")).text)
            firstResult
        }
        ui.runOnIdle {
            assertEquals(PlanMode.OFFLINE,state.planMode)
            state.changeInterfaceLanguage("en")
            state.mode="text";state.source="en";state.target="ru"
            state.changeTwoWay(false);state.changeAutomaticSpeech(false)
            state.input=source
            state.translate()
        }
        ui.waitUntil(30_000) { ui.runOnIdle { state.provisionalTextPreview!=null || !state.busy } }
        ui.runOnIdle {
            assertNotNull("real keyboard stream must show a prefix",state.provisionalTextPreview)
            assertTrue(state.output.isEmpty())
        }
        ui.waitUntil(60_000) { !state.busy }
        ui.runOnIdle {
            assertNull(state.provisionalTextPreview)
            assertEquals(baseline,state.output)
        }
        ui.onNodeWithTag("text.translation.text",useUnmergedTree=true).performScrollTo().assertTextEquals(baseline)
        ui.runOnIdle {
            state.translate()
            assertTrue(state.busy)
            state.input="A new draft"
        }
        ui.waitUntil(30_000) { !state.busy }
        ui.runOnIdle {
            assertEquals("A new draft",state.input)
            assertNull(state.provisionalTextPreview)
            assertTrue(state.output.isEmpty())
        }
        report("ANDROID_VOX_STREAM_NATIVE_AND_REAL_WORKSPACE_PASS")
    }
}
