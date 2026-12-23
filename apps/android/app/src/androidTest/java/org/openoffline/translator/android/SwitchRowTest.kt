package org.openoffline.translator.android

import android.view.KeyEvent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SwitchRowTest {
    @get:Rule val ui = createComposeRule()

    @Test fun oneNamedSwitchRespondsOnceToKeyboardLabelAndThumb() {
        val label = "Сохранять изображения с переводом"
        val value = mutableStateOf(false)
        var changes = 0
        ui.setContent {
            Column(Modifier.width(236.dp)) {
                ToggleRow(label, value.value, tag = "active") { value.value = it; changes++ }
                ToggleRow("Disabled", false, enabled = false, tag = "disabled") { fail("Disabled switch changed") }
            }
        }
        val role = SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Switch)
        ui.onAllNodes(role, useUnmergedTree = true).assertCountEquals(2)
        val row = ui.onNodeWithTag("active")
        row.assert(role).assertTextEquals(label).assertIsOff().assertHasClickAction()
        val layouts = mutableListOf<TextLayoutResult>()
        ui.onNodeWithText(label, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertTrue(layouts.single().lineCount > 1)
        assertFalse(layouts.single().hasVisualOverflow)

        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_TAB)
        row.assertIsFocused()
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_ENTER)
        row.assertIsOn()
        row.performTouchInput { click(percentOffset(.12f, .5f)) }.assertIsOff()
        row.performTouchInput { click(percentOffset(.9f, .5f)) }.assertIsOn()
        ui.onNodeWithTag("disabled").assert(role).assertTextEquals("Disabled").assertIsNotEnabled()
            .performTouchInput { click() }.assertIsOff()
        ui.runOnIdle { assertEquals(3, changes) }
    }
}
