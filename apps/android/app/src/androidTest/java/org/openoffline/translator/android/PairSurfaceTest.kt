package org.openoffline.translator.android

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.PackageCategory
import java.io.File

/** Only for the disposable, provisioned test install. No account, audible output or real recordings. */
@RunWith(AndroidJUnit4::class)
class PairSurfaceTest {
    @get:Rule val compose=createEmptyComposeRule()
    private val inst=InstrumentationRegistry.getInstrumentation()
    private val context=inst.targetContext
    private fun report(value:String) = inst.sendStatus(0,Bundle().apply { putString("stream","\nKAT,$value\n") })
    private fun <T> read(block:(TranslatorState)->T):T {
        val state=checkNotNull(current)
        return compose.runOnIdle { block(state) }
    }
    private var current:TranslatorState?=null
    private fun ready() {
        compose.waitUntil(95000) { read { !it.busy && !it.probing && it.packages.restored.value } }
        read { assertNull(it.error) }
    }
    private fun clip(name:String):File {
        val file=File(context.cacheDir,"dialog-$name.wav")
        val dir=requireNotNull(context.getExternalFilesDir(null))
        val pipe=inst.uiAutomation.executeShellCommand("cat $dir/kat-test/$name.wav")
        ParcelFileDescriptor.AutoCloseInputStream(pipe).use { src -> file.outputStream().use { src.copyTo(it) } }
        return file
    }
    private fun expect(from:String) {
        ready()
        read {
            assertNull(it.pendingPair)
            assertTrue(it.output.isNotBlank())
            assertEquals(from,it.resultSource)
            assertEquals(if(from=="ru")"en" else "ru",it.resultTarget)
            assertEquals("ru",it.source)
            assertEquals("en",it.target)
        }
    }

    @Test fun firstLaunchSelectionAndVoices() {
        val args=InstrumentationRegistry.getArguments()
        assumeTrue(context.packageName.endsWith(".acceptance") && args.getString("dialogFixtures")=="1")
        val prefs=context.getSharedPreferences("kat",0)
        assumeTrue(!prefs.getBoolean("planContent",false))
        val edit=prefs.edit().remove("probeKey").remove("setup.completed").remove("source").remove("translationModel")
            .putString("target","en").putString("setup.primary","ru").putString("setup.targets","en")
            .putString("chatgpt.mode","OFFLINE").putString("recognitionPreference","automatic")
            .putBoolean("automaticModelLoad",false).putBoolean("dialog.twoWay",true)
            .putBoolean("historyRecordText",false).putBoolean("historyRecordAudio",false)
            .putBoolean("historyRecordImages",false).putBoolean("automaticSpeechVoice",false).putBoolean("automaticSpeechText",false)
        check(edit.commit())
        val selected="Where is the train station?"
        val intent=Intent(context,MainActivity::class.java).setAction(Intent.ACTION_PROCESS_TEXT)
            .setType("text/plain").putExtra(Intent.EXTRA_PROCESS_TEXT,selected).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            ActivityScenario.launch<MainActivity>(intent).use { scenario ->
                scenario.onActivity { current=ViewModelProvider(it)[TranslatorState::class.java] }
                ready()
                read { state ->
                    assertTrue(state.needsFirstSetup)
                    assertTrue(state.twoWay)
                    val plan=state.setupPlan()
                    report("setup,${state.deviceEstimate9B},${state.deviceProjectionGflops},${plan.packages.joinToString("+") { it.backend }}")
                    assertEquals(2,plan.packages.count { it.category==PackageCategory.VOICE })
                    assertTrue(plan.packages.any { it.backend=="vox" })
                    assertTrue(plan.summary(state.packages.states.value).ready)
                    assertEquals(selected,state.input)
                    assertTrue(state.output.isEmpty())
                }
                compose.onNodeWithTag("text.source.input").assertTextEquals(selected)
                compose.openModels()
                compose.onNodeWithTag("models.languageSetup").performClick()
                compose.onNodeWithTag("setup.twoWay").assertExists()
                compose.onNodeWithTag("setup.stage.2").performClick()
                compose.onNodeWithTag("setup.recommendation").assertExists()
                compose.onNodeWithTag("setup.stage.2").performClick()
                compose.onNodeWithTag("setup.done").performClick()
                compose.onNodeWithTag("models.list").assertIsDisplayed()
                compose.onNodeWithTag("sheet.close").performClick()
                compose.onNodeWithTag("translation.access.online").performClick()
                compose.onNodeWithTag("plan.cancel").performClick()
                read {
                    assertTrue(it.setupCompleted)
                    assertEquals(PlanMode.OFFLINE,it.planMode)
                    assertFalse(it.consent.content)
                    it.translate()
                }
                expect("en")
                read { it.input="Где находится вокзал?";it.translate() }
                expect("ru")
                read { it.input="407";it.translate() }
                ready()
                read { assertNotNull(it.pendingPair);it.retryDirection("en") }
                expect("en")
                report("selection,both,retry,ok")
                read {
                    val photo=Bitmap.createBitmap(1024,256,Bitmap.Config.ARGB_8888)
                    photo.eraseColor(Color.WHITE)
                    Canvas(photo).drawText("Where is the station?",38f,148f,Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        textSize=76f;color=Color.BLACK
                    })
                    it.mode="camera"
                    it.acceptCameraPhoto(photo)
                }
                ready()
                if(read { it.pendingPair!=null }) {
                    report("photo,ambiguous")
                    read { it.retryDirection("en") }
                }
                expect("en")
                report("photo,ok")
                if(args.getString("skipVoice")=="1")return@use
                read { it.clear();it.changeRecognitionPreference("tinyasr");it.mode="voice" }
                ready()
                read { assertNotNull(it.manualPair);assertTrue(it.canRecord("en") && it.canRecord("ru")) }
                for(model in listOf("tinyasr","whisper")) {
                    if(model=="whisper") {
                        read { it.changeRecognitionPreference(model);it.prepare() }
                        ready()
                        read { assertNotNull(it.whisperPair) }
                    }
                    val languages=if(model=="whisper")listOf("ru","en") else listOf("ru")
                    for(language in languages) {
                        val file=clip("$language-date")
                        try {
                            val start=SystemClock.elapsedRealtime()
                            read { it.importAudio(Uri.fromFile(file)) }
                            expect(language)
                            read { report("foreground,$model,$language,${it.recognitionRuntime},${it.timing?.recognition},${it.timing?.translation},${SystemClock.elapsedRealtime()-start}") }
                        } finally { file.delete() }
                    }
                }
                read { it.clear();it.changeRecognitionPreference("automatic") }
            }
        } finally {
            current=null
            prefs.edit().remove("automaticModelLoad").remove("automaticSpeechVoice").remove("automaticSpeechText")
                .remove("historyRecordText").remove("historyRecordAudio").remove("historyRecordImages")
                .putString("recognitionPreference","automatic").commit()
        }
    }
}
