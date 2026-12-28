package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class KatLayoutsTest {
    private fun layout(code: String) = KatLayouts.all.single { it.code == code }

    @Test fun defaultsAndPreviousRussianSwitchSurviveUpgrade() {
        val defaults = KatLayouts.resolve(emptyList())
        assertEquals(listOf("ru", "en"), defaults.map { it.code })
        assertEquals(layout("ru"), KatLayouts.active(defaults, null, true))
        assertEquals(layout("en"), KatLayouts.active(defaults, null, false))
        assertEquals(layout("ru"), KatLayouts.active(defaults, "ru", false))
        assertEquals(defaults, KatLayouts.resolve(listOf("unknown", "")))
    }

    @Test fun userOrderWinsAndRemovingCurrentSelectsFirst() {
        val layouts = KatLayouts.resolve(listOf("fr", "xx", "es", "de", "fr"))
        assertEquals(listOf("fr", "es", "de"), layouts.map { it.code })
        assertEquals(layout("fr"), KatLayouts.active(layouts, "en", false))
        assertEquals(layout("de"), KatLayouts.active(layouts, "de", true))
    }

    @Test fun swipesFollowOrderAndWrapInBothDirections() {
        val layouts = KatLayouts.resolve(listOf("tr", "en", "uk"))
        assertEquals(layout("en"), KatLayouts.cycle(layouts, layout("tr"), 1))
        assertEquals(layout("uk"), KatLayouts.cycle(layouts, layout("tr"), -1))
        assertEquals(layout("tr"), KatLayouts.cycle(layouts, layout("uk"), 1))
        assertEquals(layout("en"), KatLayouts.cycle(layouts, layout("uk"), -1))
    }

    @Test fun deselectingLastLayoutKeepsItUsable() {
        val current = layout("pl")
        val kept = KatLayouts.resolve(emptyList(), current)
        assertEquals(listOf(current), kept)
        for (step in listOf(-1, 0, 1)) assertEquals(current, KatLayouts.cycle(kept, current, step))
    }

    @Test fun rowsFitAndHaveNoDuplicateKeys() {
        assertEquals(10, KatLayouts.all.distinctBy { it.code }.size)
        for (layout in KatLayouts.all) {
            assertEquals(3, layout.rows.size)
            assertTrue(layout.rows.all { it.length in 1..12 })
            val keys = layout.rows.joinToString("")
            assertEquals(layout.code, keys.length, keys.toSet().size)
            assertTrue(keys.all { it.isLetter() && it.isLowerCase() })
            assertTrue(keys.all { it !in layout.alternatives(it) })
            assertEquals(keys.length, keys.map { layout.label(it, true) }.toSet().size)
        }
    }

    @Test fun regionalKeysAndLongPressLettersAreReachable() {
        fun reachable(code: String, expected: String) {
            val board = layout(code)
            val keys = board.rows.joinToString("")
            val available = keys + keys.map { board.alternatives(it) }.joinToString("")
            assertTrue(code, expected.all { it in available })
        }
        reachable("ru", "абвгдеёжзийклмнопрстуфхцчшщъыьэюя")
        reachable("uk", "абвгґдеєжзиіїйклмнопрстуфхцчшщьюяʼ")
        reachable("de", "äöüß")
        reachable("fr", "àâæçéèêëîïôœùûüÿ")
        reachable("es", "áéíóúüñ")
        reachable("tr", "çğıiöşü")
        reachable("it", "àèéìòù")
        reachable("pt", "áàâãçéêíóôõú")
        reachable("pl", "ąćęłńóśźż")
        assertEquals("ё", layout("ru").alternatives('е'))
        assertEquals("İ", layout("tr").label('i', true))
        assertEquals("I", layout("tr").label('ı', true))
        assertEquals("I", layout("en").label('i', true))
        assertEquals("ẞ", layout("de").label('ß', true))
    }
}
