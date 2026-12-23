package org.openoffline.translator.android

import android.Manifest
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.view.accessibility.AccessibilityNodeInfo
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.android.packages.DownloadAccess
import org.openoffline.translator.android.packages.DownloadNetworkState

class ImageShareFlowTest {
    private val inst=InstrumentationRegistry.getInstrumentation()
    private val context=inst.targetContext
    private val ui=createEmptyComposeRule()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)

    @Test fun onlySingleGrantedContentImageIsAccepted() {
        val uri=Uri.parse("content://fixture.invalid/image")
        fun share()=Intent(Intent.ACTION_SEND).setType("image/png")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).putExtra(Intent.EXTRA_STREAM,uri)
        assertEquals(uri,share().incomingImageUri())
        assertNull(share().setFlags(0).incomingImageUri())
        assertNull(share().setType("text/plain").incomingImageUri())
        assertNull(share().setAction(Intent.ACTION_SEND_MULTIPLE).incomingImageUri())
        assertNull(share().putExtra(Intent.EXTRA_STREAM,Uri.parse("file:///tmp/sample.png")).incomingImageUri())
        assertNull(share().putExtra(Intent.EXTRA_STREAM,Uri.parse("https://example.invalid/sample.png")).incomingImageUri())
        val other=Uri.parse("content://fixture.invalid/other")
        assertNull(share().apply { clipData=ClipData.newRawUri("different",other) }.incomingImageUri())
        val multiple=ClipData.newRawUri("multiple",uri).apply{addItem(ClipData.Item(other))}
        assertNull(share().apply { clipData=multiple }.incomingImageUri())
        assertFalse(context.canReadIncomingImage(uri))
        assertFalse(context.canReadIncomingImage(Uri.parse("content://${context.packageName}.files/example.png")))
    }

    /** Exercise the legitimate separate test-app sender, not a copied URI or
     * artificial same-UID grant. Only the fixed synthetic image is accessed. */
    @Test fun previewRequiresExplicitTranslationAndReturnsToSender() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticImageShare")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        val permissions=listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)
        assumeTrue(permissions.all { context.checkSelfPermission(it)==PackageManager.PERMISSION_DENIED })
        val senderPackage=context.packageName+".test"
        // Launch the fixed external fixture as a foreground activity. Background activity
        // launches from the instrumented target UID are not reliable on recent Android.
        val automation=inst.uiAutomation
        val launch="am start -W -n $senderPackage/org.openoffline.translator.android.ImageShareSender"
        val launchResult=android.os.ParcelFileDescriptor.AutoCloseInputStream(
            automation.executeShellCommand(launch)).bufferedReader().use{it.readText()}
        assertTrue("Fixture foreground launch: $launchResult",launchResult.contains("Status: ok"))
        val label="Share synthetic screenshot"
        fun senderButton():AccessibilityNodeInfo? {
            val root=automation.rootInActiveWindow ?: return null
            if(root.packageName?.toString()!=senderPackage)return null
            return root.findAccessibilityNodeInfosByText(label).firstOrNull { it.text?.toString()==label }
        }
        try { ui.waitUntil(30_000){senderButton()!=null} } catch(e:Exception) {
            val root=automation.rootInActiveWindow
            throw AssertionError("Fixture not foreground: ${root?.packageName}; class=${root?.className}",e)
        }
        assertTrue(senderButton()?.performAction(AccessibilityNodeInfo.ACTION_CLICK)==true)
        fun resumed():MainActivity? {
            var activity:MainActivity?=null
            inst.runOnMainSync {
                activity=ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED)
                    .filterIsInstance<MainActivity>().singleOrNull()
            }
            return activity
        }
        ui.waitUntil(30_000){resumed()!=null}
        val activity=requireNotNull(resumed())
        lateinit var state:TranslatorState
        inst.runOnMainSync { state=ViewModelProvider(activity)[TranslatorState::class.java] }
        try {
            ui.waitUntil(60_000){state.packages.restored.value && state.image!=null && !state.busy}
            ui.runOnIdle {
                assertTrue(state.sharedPhotoEntry && state.sharedPhotoPending)
                assertEquals(1100,state.image?.width)
                assertEquals("camera",state.mode)
                assertTrue(state.ocrBlocks.isEmpty() && state.output.isBlank() && state.input.isBlank())
                state.choosePlan(PlanMode.OFFLINE)
                state.changeTwoWay(false);state.chooseLanguage("en",true);state.chooseLanguage("ru",false)
                state.selectTranslation("vox");state.setHistory(false);state.changeRecordImages(false)
            }
            val history=ui.runOnIdle { state.history.toList() }
            try {
                ui.waitUntil(15_000) {
                    runCatching { ui.onNodeWithTag("sharedImage.preview").assertIsDisplayed() }.isSuccess
                }
            } catch (e:Throwable) {
                val summary=runCatching{ui.onRoot(useUnmergedTree=true).printToString()}.getOrElse{"No Compose root"}
                throw AssertionError("Shared image preview never displayed: $summary",e)
            }
            ui.onNodeWithTag("sharedImage.preview").assertIsDisplayed()
            ui.onNodeWithTag("camera.preview").assertDoesNotExist()
            ui.onNodeWithTag("camera.permission").assertDoesNotExist()
            ui.onNodeWithTag("camera.capture").assertDoesNotExist()
            ui.runOnIdle { assertTrue(state.ocrBlocks.isEmpty() && state.output.isBlank() && !state.busy && state.sharedPhotoPending) }
            try {
                ui.waitUntil(20_000){runCatching { ui.onNodeWithTag("sharedImage.translate").assertIsEnabled() }.isSuccess}
            } catch(e:Throwable) {
                val diagnostic=ui.runOnIdle {
                    "source=${state.cameraSource}, target=${state.target}, model=${state.translationModel}, resolved=${state.resolvedPairModel}, installed=${state.installed}, voxStatus=${state.packages.states.value[org.openoffline.translator.android.packages.PackageCatalog.VOX_ID]}"
                }
                throw AssertionError("Translation action unavailable: $diagnostic",e)
            }
            ui.onNodeWithTag("sharedImage.translate").performScrollTo().assertIsEnabled().performClick()
            ui.waitUntil(120_000){!state.busy && state.output.isNotBlank()}
            ui.runOnIdle {
                assertTrue(state.input.contains("train",true))
                assertTrue(state.output.contains("поезд",true))
                assertTrue(state.output.contains("12"))
                assertEquals(history,state.history)
            }
            ui.onNodeWithTag("sharedImage.text").performScrollTo().performClick()
            ui.onNodeWithTag("camera.translationText").assertIsDisplayed()
            ui.onNodeWithTag("camera.copyTranslation").performScrollTo().performClick()
            ui.runOnIdle {
                val clip=context.getSystemService(android.content.ClipboardManager::class.java).primaryClip
                assertTrue(clip?.getItemAt(0)?.coerceToText(context)?.toString()?.contains("12")==true)
            }
            ui.onNodeWithTag("sheet.close").performClick()
            ui.onNodeWithTag("sharedImage.close").performClick()
            ui.waitUntil(20_000){senderButton()!=null}
            permissions.forEach { assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(it)) }
            inst.sendStatus(2,android.os.Bundle().apply { putString("stream","\nSYNTHETIC_IMAGE_SHARE_ACTUAL_PASS\n") })
        } finally { inst.runOnMainSync { if(!activity.isFinishing)activity.finish() } }
    }
    @Test fun cancelThenShareDistinctScreenshotPreservesOrdinaryDraft() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticImageShare")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        val permissions=listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)
        assertTrue(permissions.all { context.checkSelfPermission(it)==PackageManager.PERMISSION_DENIED })
        val senderPackage=context.packageName+".test"
        val automation=inst.uiAutomation
        fun sender(label:String):AccessibilityNodeInfo? {
            val root=automation.rootInActiveWindow ?: return null
            if(root.packageName?.toString()!=senderPackage)return null
            return root.findAccessibilityNodeInfosByText(label).firstOrNull{it.text?.toString()==label}
        }
        fun resumedShare():MainActivity? {
            var result:MainActivity?=null
            inst.runOnMainSync {
                result=ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED)
                    .filterIsInstance<MainActivity>().singleOrNull { it.intent.action==Intent.ACTION_SEND }
            }
            return result
        }
        fun state(activity:MainActivity):TranslatorState {
            lateinit var result:TranslatorState
            inst.runOnMainSync { result=ViewModelProvider(activity)[TranslatorState::class.java] }
            return result
        }
        fun share(label:String,width:Int):Pair<MainActivity,TranslatorState> {
            ui.waitUntil(30_000){sender(label)!=null}
            assertTrue(sender(label)?.performAction(AccessibilityNodeInfo.ACTION_CLICK)==true)
            ui.waitUntil(30_000){resumedShare()!=null}
            val activity=requireNotNull(resumedShare())
            val shared=state(activity)
            ui.waitUntil(60_000){shared.packages.restored.value && shared.image!=null && !shared.busy}
            ui.runOnIdle {
                assertTrue(shared.sharedPhotoPending && shared.sharedPhotoEntry)
                assertEquals(width,shared.image?.width)
                assertEquals("",shared.input);assertEquals("",shared.output);assertTrue(shared.ocrBlocks.isEmpty())
            }
            ui.waitUntil(15_000){runCatching{ui.onNodeWithTag("sharedImage.preview").assertIsDisplayed()}.isSuccess}
            return activity to shared
        }
        val draft="Synthetic ordinary draft 8841, not yet translated."
        androidx.test.core.app.ActivityScenario.launch(MainActivity::class.java).use { normal ->
            lateinit var ordinary:TranslatorState
            normal.onActivity {
                ordinary=ViewModelProvider(it)[TranslatorState::class.java]
                ordinary.mode="text";ordinary.input=draft
            }
            ui.waitUntil(60_000){ordinary.packages.restored.value && !ordinary.busy}
            assertEquals(draft,ui.runOnIdle{ordinary.input})
            val initialHistory=ui.runOnIdle { ordinary.history.toList() }
            val model=ui.runOnIdle {
                requireNotNull(ordinary.packages.installedPath(org.openoffline.translator.android.packages.PackageCatalog.VOX_ID))
            }
            assertEquals(362850848L,model.length())
            val digest=java.security.MessageDigest.getInstance("SHA-256")
            model.inputStream().buffered().use { input ->
                val buffer=ByteArray(1024*1024)
                while(true){val n=input.read(buffer);if(n<0)break;digest.update(buffer,0,n)}
            }
            assertEquals("8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97",
                digest.digest().joinToString(""){"%02x".format(it)})
            inst.sendStatus(2,android.os.Bundle().apply { putString("stream","\nBUNDLED_VOX_EXACT_SHA_PASS\n") })
            val launch="am start -W -n $senderPackage/org.openoffline.translator.android.ImageShareSender"
            val status=android.os.ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(launch))
                .bufferedReader().use{it.readText()}
            assertTrue(status.contains("Status: ok"))
            val firstLabel="Share synthetic screenshot"
            val secondLabel="Share second synthetic screenshot"
            val (first,firstState)=share(firstLabel,1100)
            try {
                ui.onNodeWithTag("sharedImage.close").performClick()
                ui.waitUntil(20_000){sender(firstLabel)!=null}
                assertTrue(firstState.ocrBlocks.isEmpty() && firstState.output.isBlank())
            } finally {inst.runOnMainSync{if(!first.isFinishing)first.finish()}}
            val (second,secondState)=share(secondLabel,900)
            try {
                assertNotSame(firstState,secondState);assertNotSame(ordinary,secondState)
                ui.runOnIdle {
                    secondState.choosePlan(PlanMode.OFFLINE)
                    secondState.changeTwoWay(false);secondState.chooseLanguage("en",true);secondState.chooseLanguage("ru",false)
                    secondState.selectTranslation("vox");secondState.setHistory(false);secondState.changeRecordImages(false)
                    assertTrue(secondState.sharedPhotoPending && secondState.ocrBlocks.isEmpty())
                }
                ui.waitUntil(20_000){runCatching{ui.onNodeWithTag("sharedImage.translate").assertIsEnabled()}.isSuccess}
                ui.onNodeWithTag("sharedImage.translate").performScrollTo().performClick()
                ui.waitUntil(120_000){!secondState.busy && secondState.output.isNotBlank()}
                ui.runOnIdle {
                    assertTrue(secondState.input.contains("bus",true))
                    assertTrue(secondState.output.contains("автобус",true))
                    assertTrue(secondState.output.contains("34"))
                    assertFalse(secondState.input.contains("train",true))
                    assertFalse(secondState.output.contains("12"))
                    assertEquals(initialHistory,secondState.history)
                }
                ui.onNodeWithTag("sharedImage.close").performClick()
                ui.waitUntil(20_000){sender(secondLabel)!=null}
            } finally {inst.runOnMainSync{if(!second.isFinishing)second.finish()}}
            // Return from the fixture's own task using the same Back action a user
            // would use. ActivityScenario.moveToState cannot foreground another task.
            android.os.ParcelFileDescriptor.AutoCloseInputStream(
                automation.executeShellCommand("input keyevent KEYCODE_BACK")).use { it.readBytes() }
            ui.waitUntil(20_000) {
                var foreground=false
                inst.runOnMainSync {
                    foreground=ActivityLifecycleMonitorRegistry.getInstance().getActivitiesInStage(Stage.RESUMED)
                        .filterIsInstance<MainActivity>().any {
                            ViewModelProvider(it)[TranslatorState::class.java]===ordinary
                        }
                }
                foreground
            }
            normal.onActivity {
                val still=ViewModelProvider(it)[TranslatorState::class.java]
                assertSame(ordinary,still)
                assertEquals("text",still.mode);assertEquals(draft,still.input);assertEquals(initialHistory,still.history)
            }
            permissions.forEach { assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(it)) }
            inst.sendStatus(2,android.os.Bundle().apply { putString("stream","\nSYNTHETIC_IMAGE_SHARE_WARM_DRAFT_PASS\n") })
        }
    }

}
