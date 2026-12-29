package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CancellationException

class CameraTranslationTest {
    private val en = CameraTranslation.Route("en", "ru", "vox", true)

    @Test fun repeatedLinesKeepEveryPositionAndDoNotFoldPricesOrCase() {
        val lines = listOf("A", "B", "A", "a", "1.25", "125", "B", "A")
        val calls = mutableListOf<String>()
        val result = CameraTranslation(1).translate(lines, en, {}) { calls.add(it); "tr-$it" }
        assertEquals(lines.map { "tr-$it" }, result.map { it.text })
        assertEquals(lines.distinct(), calls)
    }

    @Test fun reuseDependsOnLanguageModelAndQualityAndIsBounded() {
        val memo = CameraTranslation(2)
        var calls = 0
        fun frame(route: CameraTranslation.Route, vararg lines: String) {
            memo.translate(lines.toList(), route, {}) { ++calls; it }
        }
        frame(en, "A", "B")
        frame(en, "A", "C")
        frame(en, "A", "B")
        assertEquals(4, calls)
        val index = en.copy(model = "index")
        frame(index, "A")
        frame(index.copy(quality = false), "A")
        frame(index.copy(target = "fr"), "A")
        frame(index.copy(target = "fr", source = "es"), "A")
        assertEquals(8, calls)
        frame(en, "x".repeat(2200))
        frame(en, "x".repeat(2200))
        assertEquals(10, calls)
    }

    @Test fun cancellationAndFailureNeverCacheAPartialAnswer() {
        val memo = CameraTranslation(5)
        var cancelled = false
        assertThrows(CancellationException::class.java) {
            memo.translate(listOf("Go"), en, { if (cancelled) throw CancellationException() }) {
                cancelled = true
                "stale"
            }
        }
        assertThrows(IllegalStateException::class.java) {
            memo.translate(listOf("Go"), en, {}) { error("failed") }
        }
        var guards = 0
        val result = memo.translate(listOf("Go", "Go", "Go"), en, { guards++ }) { "Идти" }
        assertEquals(List(3) { "Идти" }, result.map { it.text })
        assertEquals(4, guards)
    }

    @Test fun twoSwappedPriceTagsCannotCancelEachOtherOut() {
        val tags = listOf("USD 10", "USD 20", "USD 10")
        val result = CameraTranslation().translate(tags, en, {}) {
            if (it == "USD 10") "20 долларов" else "10 долларов"
        }
        assertTrue(result.all { it.checkAmounts })
        val vi = CameraTranslation.Route("vi", "ru", "vox", true)
        val lost = CameraTranslation().translate(listOf("500 đồng", "500 đồng"), vi, {}) { "500 мл" }
        assertTrue(lost.all { it.checkAmounts && it.text == "500 мл" })
    }

    @Test fun successfulFramesThrottleOnlyBrieflyAndNeverAcrossCameraRevisions() {
        val gate = CameraRefresh()
        fun sample(level: Int, rev: Long = 1) = CameraSample(800, 600, rev, intArrayOf(90, 90, 90, level))
        val original = sample(90)
        assertFalse(gate.maySkip(original, 1000))
        gate.completed(original, 1000)
        assertTrue(gate.maySkip(sample(94), 1350))
        assertTrue(gate.maySkip(original, 2050))
        assertFalse(gate.maySkip(original, 2400))
        gate.completed(original, 2500)
        assertFalse(gate.maySkip(sample(95), 2850))
        assertFalse(gate.maySkip(original, 2900))
        assertFalse(original.moved(sample(95)))
        assertTrue(original.moved(sample(120)))
        assertTrue(original.moved(sample(90, 2)))
        gate.completed(original, 3000)
        assertFalse(gate.maySkip(sample(90, 2), 3100))
        gate.completed(original, 4000)
        gate.reset()
        assertFalse(gate.maySkip(original, 4010))
    }
}
