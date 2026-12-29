package org.openoffline.translator.android

import org.openoffline.translator.inference.IndexLanguage
import org.junit.Assert.*
import org.junit.Test
import java.text.Collator
import java.text.Normalizer
import java.util.Locale

class LanguagePickerIndexTest {
    private val favorites = setOf("ru", "en", "vi")
    private val queries = listOf("", " ", "Рус", "en", "tiếng", "espanol", "Vietnamese", "zh", "not-a-language")

    private fun title(l: IndexLanguage, ui: String) = UiStrings.languageName(l.id, l.russian, l.english, ui)
    private fun native(l: IndexLanguage): String {
        val locale = Locale.forLanguageTag(l.id)
        return locale.getDisplayLanguage(locale).takeIf { it.isNotBlank() && it != l.id } ?: l.english
    }
    private fun normalize(s: String) = Normalizer.normalize(s, Normalizer.Form.NFD)
        .replace(Regex("\\p{M}+"), "").lowercase(Locale.ROOT)
    private fun legacyMatches(l: IndexLanguage, q: String, ui: String): Boolean {
        val term = normalize(q.trim())
        return listOf(l.id, l.russian, l.english, native(l), title(l,ui)).any { normalize(it).contains(term) }
    }

    @Test fun voiceSearchPrioritizesTheActivePairAndExactCodesWithoutHidingBalinese() {
        val supported=setOf("de","fr","en","ru","ban","es","vi")
        val index=LanguagePickerIndex(TranslationLanguages.online,"en",LanguagePickerIndex.Order.DISPLAY)
        fun find(query:String) = voiceLanguageOrder(index,supported,query,"ru","en")
        assertEquals(listOf("ru","en"),find("").take(2))
        assertEquals(supported,find("").toSet())
        assertEquals(supported.size,find(" ").size)
        assertEquals("en",find(" EN ").first())
        assertEquals(listOf("ban"),find("Balinese"))
        assertEquals(listOf("es"),find("espanol"))
        assertEquals(listOf("ru"),find("русский"))
        assertTrue(find("Japanese").isEmpty())
    }

    @Test fun preservesCatalogAndLocalizedOrderingAndSearchesNativeNames() {
        for (ui in listOf("ru", "en", "es", "tr")) for (online in listOf(false, true)) {
            val languages = TranslationLanguages.choices(online)
            val collator = Collator.getInstance(Locale.forLanguageTag(ui))
            for (order in LanguagePickerIndex.Order.entries) {
                val expectedOrder = when (order) {
                    LanguagePickerIndex.Order.CATALOG -> languages
                    LanguagePickerIndex.Order.DISPLAY -> languages.sortedBy { title(it, ui) }
                    LanguagePickerIndex.Order.LOCALIZED -> languages.sortedWith { a,b -> collator.compare(title(a,ui),title(b,ui)) }
                }
                val index = LanguagePickerIndex(languages, ui, order)
                assertEquals(expectedOrder.map { it.id }, index.rows.map { it.id })
                for (q in queries) {
                    val expected = expectedOrder.filter { legacyMatches(it,q,ui) }.map { it.id }
                    assertEquals("$ui $online $order $q", expected,index.matches(q).map { it.id })
                    val groups = index.groups(q,favorites)
                    assertEquals(expected.filter { it in favorites },groups.favorites.map { it.id })
                    assertEquals(expected.filterNot { it in favorites },groups.others.map { it.id })
                    assertEquals(expected.isEmpty(),groups.isEmpty)
                }
                for (row in index.rows) {
                    assertEquals(title(row.language,ui),row.title)
                    assertEquals(languageRowSubtitle(row.language,ui,row.title),row.subtitle)
                }
            }
        }
    }

    @Test fun explicitCodesRegionalTagsAndPrefixesBeatUnrelatedFavoriteNames() {
        val index = LanguagePickerIndex(TranslationLanguages.online, "en", LanguagePickerIndex.Order.DISPLAY)
        for (query in listOf("en", "ar", "he", "de", "es", "vi", "uk", "hi", "no", "ru", "tr")) {
            val matches = index.sections(" " + query.uppercase() + " ", setOf("fr","de","ru","es"))
            assertTrue(matches.favorites.isEmpty())
            assertEquals(query, matches.others.first().id)
            assertEquals(index.matches(query).toSet(), matches.others.toSet())
        }
        assertEquals(index.groups("", favorites),index.sections("", favorites))
        for ((term, code) in listOf("en_US" to "en", "pt-BR" to "pt", "es-419" to "es",
            "sr_Latn" to "sr-Latn", "uz-Cyrl-UZ" to "uz-Cyrl", "espanol" to "es"))
            assertEquals(code, index.rankedMatches(term).first().id)
        assertTrue(index.rankedMatches("no-such-language").isEmpty())
    }

    @Test fun changingFavoritesDoesNotChangeSearchOrCatalog() {
        val index = LanguagePickerIndex(TranslationLanguages.choices(false), "en")
        val first = index.groups("Japanese", setOf("en"))
        val second = index.groups("Japanese", setOf("en","ja"))
        assertTrue(first.favorites.isEmpty())
        assertEquals(listOf("ja"),second.favorites.map { it.id })
        assertEquals(first.others.map { it.id }.toSet(), (second.favorites+second.others).map { it.id }.toSet())
    }

    @Test fun reopensReuseImmutableCacheWithoutMixingLocaleOrOnlineCatalog() {
        val offline = TranslationLanguages.choices(false)
        val online = TranslationLanguages.choices(true)
        val first = LanguagePickerIndexCache.index(offline,"en",LanguagePickerIndex.Order.DISPLAY)
        assertSame(first,LanguagePickerIndexCache.index(offline,"en",LanguagePickerIndex.Order.DISPLAY))
        assertNotSame(first,LanguagePickerIndexCache.index(offline,"ru",LanguagePickerIndex.Order.DISPLAY))
        assertNotSame(first,LanguagePickerIndexCache.index(online,"en",LanguagePickerIndex.Order.DISPLAY))
        assertFalse(first.rows.any { it.id=="ban" })
        assertTrue(LanguagePickerIndexCache.index(online,"en").rows.any { it.id=="ban" })
    }

    @Test fun measureSetupSearchWithoutTimingAssertions() {
        val catalog = TranslationLanguages.choices(false)
        val rounds = 20
        var check = 0
        for (ui in listOf("ru","en","es","tr")) {
            val start = System.nanoTime()
            val index = LanguagePickerIndex(catalog, ui)
            val init = (System.nanoTime()-start)/1e6
            val warmStart = System.nanoTime()
            index.prepareSearch()
            val warm = (System.nanoTime()-warmStart)/1e6
            val oldStart = System.nanoTime()
            repeat(rounds) { for (q in queries) check += catalog.count { legacyMatches(it,q,ui) } }
            val old = (System.nanoTime()-oldStart)/1e6/(rounds*queries.size)
            val newStart = System.nanoTime()
            repeat(rounds) { for (q in queries) check += index.matches(q).size }
            val new = (System.nanoTime()-newStart)/1e6/(rounds*queries.size)
            println("ANDROID_LANGUAGE_CATALOG $ui n=${catalog.size} init=${init}ms warm=${warm}ms legacy=${old}ms cached=${new}ms")
        }
        assertTrue(check>0)
    }
}

class TranslationQualitySwitchTest {
    @org.junit.Test fun visibilityAndModelReadiness() {
        fun option(probe:Boolean,index:Boolean,compact:Boolean=true,checked:Boolean=false,online:Boolean=false,busy:Boolean=false)=
            TranslationQualitySwitch.resolve(probe,checked,index,compact,online,busy)
        org.junit.Assert.assertFalse(option(false,true).visible)
        org.junit.Assert.assertFalse(option(false,true).enabled)
        org.junit.Assert.assertTrue(option(true,false).visible)
        org.junit.Assert.assertFalse(option(true,false).enabled)
        org.junit.Assert.assertTrue(option(true,true).enabled)
        org.junit.Assert.assertFalse(option(true,true,false).enabled)
        org.junit.Assert.assertFalse(option(true,true,online=true).enabled)
        org.junit.Assert.assertFalse(option(true,true,busy=true).enabled)
        org.junit.Assert.assertTrue(option(true,true,checked=true).checked)
        org.junit.Assert.assertFalse(option(true,true).checked)
    }
}
