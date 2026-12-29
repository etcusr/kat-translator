package org.openoffline.translator.android

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.text.SpannableString
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TextShareFlowTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val compose = createEmptyComposeRule()
    @get:Rule val environment = UiTestEnvironment.wrap(compose)

    private fun incoming(action: String, mime: String = "text/plain") =
        Intent(action).setType(mime).setPackage(context.packageName)

    @Test fun resolvesPlainTextAndSingleImageOnlyForSupportedActions() {
        val manager = context.packageManager
        for (action in listOf(Intent.ACTION_SEND, Intent.ACTION_PROCESS_TEXT)) {
            assertEquals(MainActivity::class.java.name, incoming(action).resolveActivity(manager)?.className)
        }
        assertEquals(MainActivity::class.java.name,incoming(Intent.ACTION_SEND,"image/png").resolveActivity(manager)?.className)
        assertNull(incoming(Intent.ACTION_PROCESS_TEXT,"image/png").resolveActivity(manager))
        for (type in listOf("text/html", "audio/wav")) {
            assertNull(incoming(Intent.ACTION_SEND, type).resolveActivity(manager))
        }
        assertNull(incoming(Intent.ACTION_SEND_MULTIPLE).resolveActivity(manager))
    }

    @Test fun rejectsStreamsBlankTextAndMismatchedExtras() {
        val share = incoming(Intent.ACTION_SEND)
        assertNull(share.putExtra(Intent.EXTRA_STREAM, Uri.parse("content://example.invalid/fixture")).incomingText())
        assertNull(share.putExtra(Intent.EXTRA_PROCESS_TEXT, "not a share").incomingText())
        assertNull(share.putExtra(Intent.EXTRA_TEXT, " \n\t").incomingText())
        assertNull(incoming(Intent.ACTION_PROCESS_TEXT).putExtra(Intent.EXTRA_TEXT, "not a selection").incomingText())
        assertNull(incoming(Intent.ACTION_SEND, "image/png").putExtra(Intent.EXTRA_TEXT, "caption").incomingText())
    }

    @Test fun replacementRequiresAnExplicitlyWritableProcessTextRequest() {
        val intent = incoming(Intent.ACTION_PROCESS_TEXT)
        assertFalse(intent.editableSelection())
        assertFalse(intent.putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true).editableSelection())
        assertTrue(intent.putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, false).editableSelection())
        assertFalse(intent.setAction(Intent.ACTION_SEND).editableSelection())
    }

    @Test fun writableEditorReceivesOnlyTheConfirmedFinalTranslation() {
        assumeTrue(context.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("generatedSelection") == "1")
        val text = "  Доброе утро!\n"
        val intent = incoming(Intent.ACTION_PROCESS_TEXT).setClass(context, MainActivity::class.java)
            .putExtra(Intent.EXTRA_PROCESS_TEXT, text)
            .putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, false)
        ActivityScenario.launchActivityForResult<MainActivity>(intent).use { scenario ->
            lateinit var state: TranslatorState
            scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
            compose.waitUntil(30_000) { state.packages.restored.value && !state.busy }
            compose.onNodeWithTag("text.replaceSelection").assertDoesNotExist()
            compose.runOnIdle {
                state.setHistory(false)
                state.changeAutomaticSpeech(false)
                state.changeTwoWay(false)
                state.chooseLanguage("ru", true)
                state.chooseLanguage("en", false)
                state.selectTranslation("vox")
                state.translate()
                assertNull(state.replacementFor(text))
            }
            compose.waitUntil(30_000) { !state.busy }
            compose.runOnIdle {
                assertNull(state.error)
                assertTrue(state.output.isNotBlank())
                assertNotNull(state.replacementFor(text))
                state.input = "Изменённый черновик"
                assertNull(state.replacementFor(text))
                state.input = text
                assertNull(state.replacementFor(text))
                state.translate()
            }
            compose.waitUntil(30_000) { !state.busy }
            val expected = compose.runOnIdle { "  " + state.output.trim() + "\n" }
            scenario.recreate()
            compose.onNodeWithTag("text.replaceSelection").performScrollTo().performClick()
            val result = scenario.result
            assertEquals(android.app.Activity.RESULT_OK, result.resultCode)
            assertEquals(expected, requireNotNull(result.resultData).getStringExtra(Intent.EXTRA_PROCESS_TEXT))
        }
    }

    @Test fun sharedTextIsEditableAndRecreationKeepsTheDraft() {
        assumeTrue(context.packageName.endsWith(".acceptance"))
        val sample = "  Where is the train station?\nБилет на 12:45 🚆  "
        val intent = incoming(Intent.ACTION_SEND)
            .putExtra(Intent.EXTRA_TEXT, SpannableString(sample) as CharSequence)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        ActivityScenario.launch<MainActivity>(intent).use { scenario ->
            scenario.onActivity { activity ->
                val state = ViewModelProvider(activity)[TranslatorState::class.java]
                assertEquals("text", state.mode)
                assertEquals(sample, state.input)
                assertEquals("", state.output)
                state.input = "edited draft"
            }
            scenario.recreate()
            scenario.onActivity { activity ->
                val state = ViewModelProvider(activity)[TranslatorState::class.java]
                assertEquals("edited draft", state.input)
                assertEquals("", state.output)
                assertFalse(state.recording)
            }
        }
    }

    @Test fun bothTextEntriesUseTheSameSetupDecisionAndLeaveNormalSetupPending() {
        assumeTrue(context.packageName.endsWith(".acceptance"))
        assumeTrue(!context.getSharedPreferences("kat", 0).contains("setup.completed"))
        for ((action, key) in listOf(
            Intent.ACTION_PROCESS_TEXT to Intent.EXTRA_PROCESS_TEXT,
            Intent.ACTION_SEND to Intent.EXTRA_TEXT
        )) {
            val intent = incoming(action).putExtra(key, "Sample")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ActivityScenario.launch<MainActivity>(intent).use { scenario ->
                lateinit var state: TranslatorState
                scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
                compose.waitUntil(60_000) { state.packages.restored.value }
                compose.runOnIdle {
                    assertTrue(state.needsFirstSetup)
                    assertFalse(state.setupCompleted)
                    assertEquals("Sample", state.input)
                    assertTrue(state.output.isEmpty())
                    assertFalse(state.busy)
                }
                if (compose.runOnIdle { state.resolvedPairModel != null }) {
                    compose.onNodeWithTag("sheet.close").assertDoesNotExist()
                    compose.onNodeWithTag("text.source.input").assertTextEquals("Sample")
                        .performTextReplacement("Revised")
                    compose.onNodeWithTag("toolbar.settings").performClick()
                    compose.onNodeWithTag("settings.open.setup").performClick()
                    assertSetupVisible()
                    compose.onNodeWithTag("sheet.close").performClick()
                    compose.onNodeWithTag("settings.open.setup").assertIsDisplayed()
                    compose.onNodeWithTag("sheet.close").performClick()
                    compose.runOnIdle {
                        assertFalse(state.setupCompleted)
                        assertEquals("Revised", state.input)
                        assertTrue(state.output.isEmpty())
                    }
                } else {
                    assertSetupVisible()
                }
            }
        }
        ActivityScenario.launch(MainActivity::class.java).use {
            assertSetupVisible()
        }
    }

    private fun assertSetupVisible() {
        // Language controls appear only after the device check finishes.
        compose.waitUntil(90_000) {
            compose.onAllNodesWithTag("setup.twoWay").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag("sheet.close").assertIsDisplayed()
        compose.onNodeWithTag("setup.twoWay").assertExists()
    }

    @Test fun secondIncomingTextPreservesTheEarlierActivityDraftOnBack() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(context.packageName.endsWith(".acceptance") &&
            android.os.Build.HARDWARE=="ranchu" && InstrumentationRegistry.getArguments().getString("syntheticTextDraft")=="1")
        val permissions=listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)
        assumeTrue(permissions.all { context.checkSelfPermission(it)==PackageManager.PERMISSION_DENIED })
        val first=incoming(Intent.ACTION_SEND).putExtra(Intent.EXTRA_TEXT,"Earlier text").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        ActivityScenario.launch<MainActivity>(first).use { scenario ->
            lateinit var original: MainActivity
            scenario.onActivity { activity ->
                original=activity
                val state=ViewModelProvider(activity)[TranslatorState::class.java]
                assertEquals("Earlier text",state.input)
                state.input="Edited original draft"
            }
            fun report(line:String) = inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\n$line\n") })
            fun waitReady(activity:MainActivity) {
                lateinit var state:TranslatorState
                inst.runOnMainSync { state=ViewModelProvider(activity)[TranslatorState::class.java] }
                compose.waitUntil(60_000) {
                    var ready=false
                    inst.runOnMainSync { ready=state.packages.restored.value && !state.busy && state.resolvedPairModel != null }
                    ready
                }
                compose.onNodeWithTag("text.source.input").assertIsDisplayed()
                val sheets=compose.onAllNodesWithTag("sheet.close").fetchSemanticsNodes().size
                report("Text handoff ready sheetCount=$sheets")
                assertEquals("No settings or onboarding sheet should absorb Back",0,sheets)
            }
            waitReady(original)
            scenario.onActivity { activity ->
                activity.startActivity(incoming(Intent.ACTION_PROCESS_TEXT).putExtra(Intent.EXTRA_PROCESS_TEXT,"New selected text"))
            }
            fun resumed(): MainActivity? {
                var foreground:MainActivity?=null
                inst.runOnMainSync {
                    foreground=androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
                        .getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED)
                        .filterIsInstance<MainActivity>().singleOrNull()
                }
                return foreground
            }
            compose.waitUntil(30_000) { resumed()?.let { it !== original } == true }
            val second=requireNotNull(resumed())
            assertNotSame(original,second)
            waitReady(second)
            inst.runOnMainSync {
                val state=ViewModelProvider(second)[TranslatorState::class.java]
                assertEquals("text",state.mode)
                assertEquals("New selected text",state.input)
                assertEquals("",state.output)
                assertEquals("Edited original draft",ViewModelProvider(original)[TranslatorState::class.java].input)
            }
            androidx.test.espresso.Espresso.pressBack()
            report("Post-Back resumed original=${resumed() === original}, second=${resumed() === second}")
            compose.waitUntil(30_000) { resumed() === original }
            scenario.onActivity { activity ->
                val state=ViewModelProvider(activity)[TranslatorState::class.java]
                assertEquals("Edited original draft",state.input)
                assertEquals("",state.output)
                assertFalse(state.recording)
            }
        }
        for (permission in permissions) assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nTEXT_HANDOFF_DRAFT_PRESERVED\n") })
    }

    @Test fun selectionStillUsesProcessTextWithoutHardwarePermissions() {
        assumeTrue(context.packageName.endsWith(".acceptance"))
        val permissions = listOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)
        assumeTrue(permissions.all { context.checkSelfPermission(it) == PackageManager.PERMISSION_DENIED })
        val intent = incoming(Intent.ACTION_PROCESS_TEXT)
            .putExtra(Intent.EXTRA_PROCESS_TEXT, "Selected sample")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        ActivityScenario.launch<MainActivity>(intent).use { scenario ->
            scenario.onActivity { activity ->
                val state = ViewModelProvider(activity)[TranslatorState::class.java]
                assertEquals("text", state.mode)
                assertEquals("Selected sample", state.input)
                assertEquals("", state.output)
            }
        }
        for (permission in permissions) {
            assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
        }
    }
}
