package org.openoffline.translator.android

import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File

class SetupScrollTest {
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun shortWindowWithLargeTextScrollsAllTheWayThroughTheActions() {
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(30_000) { state.packages.restored.value && !state.busy }
        ui.runOnIdle {
            ui.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, 1.7f),
                    LocalUiLanguage provides "ru") {
                    Box(Modifier.size(320.dp, 212.dp)) { LanguageSetupSheet(state) {} }
                }
            }
        }
        val probe = ui.onNodeWithTag("setup.probe")
        val download = ui.onNodeWithTag("setup.download")
        probe.performScrollTo().assertIsDisplayed()
        download.assertIsNotDisplayed()
        download.performScrollTo().assertIsDisplayed()
        probe.assertIsNotDisplayed()
        probe.performScrollTo().assertIsDisplayed()
    }

    @Test fun scrollingKeepsQuickSetupControlsSeparate() {
        val inst = InstrumentationRegistry.getInstrumentation()
        ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java].changeInterfaceLanguage("ru") }
        ui.waitUntil(30_000) { ui.onAllNodesWithTag("toolbar.settings").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.setup").performScrollTo().performClick()
        ui.waitUntil(90_000) { ui.onAllNodesWithTag("setup.download").fetchSemanticsNodes().isNotEmpty() }
        val scroll = ui.onNode(hasScrollAction() and hasAnyDescendant(hasTestTag("setup.probe")), useUnmergedTree = true)
        val header = ui.onNodeWithTag("sheet.header")
        val bytes = ui.onNodeWithTag("setup.bytes")
        val panel = ui.onNodeWithTag("sheet.container")
        val top = header.fetchSemanticsNode().boundsInRoot
        val bottom = bytes.fetchSemanticsNode().boundsInRoot
        val viewport = scroll.fetchSemanticsNode().boundsInRoot
        assertTrue("No scroll room $viewport", viewport.height > 0)
        assertTrue("Overlapping panels $top $viewport $bottom", top.bottom <= viewport.top && viewport.bottom <= bottom.top)
        val range = scroll.fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange]
        val positions = mutableSetOf<Int>()
        val errors = mutableSetOf<String>()
        val frames = inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("generatedSetup") == "1"
        for ((i, fraction) in listOf(0f, .17f, .56f, .78f, .67f, .75f, .82f, .95f, 20f, -.55f, -.9f, -20f).withIndex()) {
            if (i > 0) scroll.performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, viewport.height * fraction) }
            ui.waitForIdle()
            positions += ui.runOnIdle { range.value().toInt() }
            header.assertIsDisplayed()
            bytes.assertIsDisplayed()
            assertEquals(top, header.fetchSemanticsNode().boundsInRoot)
            assertEquals(bottom, bytes.fetchSemanticsNode().boundsInRoot)
            if (frames) {
                val bitmap = panel.captureToImage().asAndroidBitmap()
                File(inst.targetContext.cacheDir, "setup-$i.png").outputStream().use {
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
                }
                bitmap.recycle()
            }
            val texts = ui.onAllNodes(hasAnyAncestor(hasTestTag("sheet.container")) and
                SemanticsMatcher.keyIsDefined(SemanticsProperties.Text),
                useUnmergedTree = true).fetchSemanticsNodes().filter { it.layoutInfo.isPlaced && !it.boundsInRoot.isEmpty }
            for ((n, node) in texts.withIndex()) for (other in texts.drop(n+1)) {
                val overlap = node.boundsInRoot.intersect(other.boundsInRoot)
                if (overlap.width > 2 && overlap.height > 2) {
                    errors += node.config[SemanticsProperties.Text].toString().take(40) + " / " +
                        other.config[SemanticsProperties.Text].toString().take(40) + " $overlap"
                }
            }
        }
        assertTrue("No actual scrolling $positions", positions.size >= 4)
        assertTrue(errors.joinToString("\n"), errors.isEmpty())
        ui.onNodeWithTag("sheet.close").performClick()
    }
}
