package org.openoffline.translator.android

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.pm.PackageManager
import android.os.SystemClock
import android.view.accessibility.AccessibilityNodeInfo
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import android.view.KeyEvent
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
private val context get() = instrumentation.targetContext
private val automation get() = instrumentation.uiAutomation

internal fun clickPermission(id: String) {
    val info = automation.serviceInfo
    info.flags = info.flags or AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
    automation.serviceInfo = info
    val deadline = SystemClock.elapsedRealtime() + 10_000
    do {
        val button = automation.rootInActiveWindow
            ?.findAccessibilityNodeInfosByViewId("com.android.permissioncontroller:id/$id")
            ?.firstOrNull()
        if (button?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true) return
        Thread.sleep(80)
    } while (SystemClock.elapsedRealtime() < deadline)
    fail("Android permission button missing: $id")
}

private fun requireFreshPermission(permission: String) {
    assumeTrue(context.packageName.endsWith(".acceptance"))
    assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
    assertFalse(context.getSharedPreferences("kat-permissions", 0).getBoolean(permission, false))
}

/** Run on a fresh AOSP acceptance emulator. No model or media input required. */
@RunWith(AndroidJUnit4::class)
class CameraPermissionFlowTest {
    val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    private fun cancelPicker(tag: String) {
        if (tag == "voice.import") ui.onNodeWithTag(tag).performScrollTo()
        ui.onNodeWithTag(tag).assertIsDisplayed().performClick()
        val pickers = if (tag == "voice.import") setOf("com.android.documentsui")
            else setOf("com.android.documentsui", "com.android.providers.media.module")
        ui.waitUntil(10_000) { automation.rootInActiveWindow?.packageName?.toString() in pickers }
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        ui.waitUntil(10_000) { automation.rootInActiveWindow?.packageName == context.packageName }
        requireFreshPermission(Manifest.permission.RECORD_AUDIO)
        requireFreshPermission(Manifest.permission.CAMERA)
    }

    @Test fun openAndImportWithoutPromptThenDenyAndRetry() {
        requireFreshPermission(Manifest.permission.CAMERA)
        requireFreshPermission(Manifest.permission.RECORD_AUDIO)
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("sheet.close").fetchSemanticsNodes().isNotEmpty() ||
                ui.onAllNodesWithTag("mode.voice").fetchSemanticsNodes().isNotEmpty()
        }
        if (ui.onAllNodesWithTag("sheet.close").fetchSemanticsNodes().isNotEmpty())
            ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("mode.voice").performClick()
        cancelPicker("voice.import")
        ui.onNodeWithTag("mode.camera").performClick()
        ui.onNodeWithTag("camera.permission").assertIsDisplayed()
        requireFreshPermission(Manifest.permission.CAMERA)
        cancelPicker("camera.gallery")
        ui.onNodeWithTag("camera.capture").performClick()
        clickPermission("permission_deny_button")
        ui.onNodeWithTag("camera.close").performClick()
        ui.onNodeWithTag("mode.camera").performClick()
        ui.onNodeWithTag("camera.gallery").assertIsEnabled()
        ui.onNodeWithTag("camera.permission").assertIsDisplayed().performClick()
        clickPermission("permission_deny_and_dont_ask_again_button")
        ui.onNodeWithTag("camera.permission").performClick()
        ui.waitUntil(10_000) { automation.rootInActiveWindow?.packageName == "com.android.settings" }
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        ui.waitUntil(10_000) { automation.rootInActiveWindow?.packageName == context.packageName }
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
        ui.onNodeWithTag("camera.permission").assertIsDisplayed()
        ui.onNodeWithTag("camera.gallery").assertIsEnabled()
        ui.onNodeWithTag("camera.close").performClick()
        requireFreshPermission(Manifest.permission.RECORD_AUDIO)
    }
}

/** Exercise the real gate without loading speech models or recording audio. */
@RunWith(AndroidJUnit4::class)
class MicrophonePermissionFlowTest {
    @get:Rule val ui = createComposeRule()

    @Test fun longNoticeHasSeparateReasonAndKeyboardAction() {
        val reason = "Kayıt için mikrofon erişimine izin verin. İzin vermeden de ses dosyası açabilirsiniz."
        var clicks = 0
        ui.setContent {
            CompositionLocalProvider(LocalUiLanguage provides "tr") {
                Box(Modifier.width(160.dp)) {
                    val gate = RuntimePermissionGate(false, true, true, { error("Unexpected recording") }, { clicks++ })
                    PermissionAccessNotice(reason, gate, "notice")
                }
            }
        }
        val explanation = ui.onNodeWithTag("notice.reason")
        explanation.assertTextEquals(reason).assertHasNoClickAction().assertIsDisplayed()
        val button = ui.onNodeWithTag("notice")
        button.assertTextEquals("Android ayarlarını aç").assertHasClickAction().assertIsDisplayed()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
        for (node in listOf(explanation, ui.onNodeWithText("Android ayarlarını aç", useUnmergedTree = true))) {
            val layouts = mutableListOf<TextLayoutResult>()
            node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val layout = layouts.single()
            assertFalse("${layout.layoutInput.text} overflow in ${layout.size} (width=${layout.didOverflowWidth}, height=${layout.didOverflowHeight})", layout.hasVisualOverflow)
            assertTrue(layouts.single().lineCount > 1)
        }
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_TAB)
        button.assertIsFocused()
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_ENTER)
        ui.runOnIdle { assertEquals(1, clicks) }
    }

    @Test fun grantingFromNoticeDoesNotStartRecording() {
        requireFreshPermission(Manifest.permission.RECORD_AUDIO)
        var starts = 0
        ui.setContent {
            val mic = rememberRuntimePermission(Manifest.permission.RECORD_AUDIO) { starts++ }
            if (mic.asked && !mic.granted) {
                PermissionAccessNotice("Record", mic, "voice.permission")
            } else {
                Button(onClick = mic.request, modifier = Modifier.testTag("record")) { Text("Record") }
            }
        }
        ui.onNodeWithTag("record").performClick()
        clickPermission("permission_deny_button")
        ui.onNodeWithTag("voice.permission").performClick()
        clickPermission("permission_allow_foreground_only_button")
        ui.waitUntil(10_000) { context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED }
        ui.onNodeWithTag("record").assertExists()
        ui.runOnIdle { assertEquals(0, starts) }
        ui.onNodeWithTag("record").performClick()
        ui.runOnIdle { assertEquals(1, starts) }
    }
}
