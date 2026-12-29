package org.openoffline.translator.android

import org.openoffline.translator.inference.IndexLanguage
import java.text.Collator
import java.text.Normalizer
import java.util.Locale

/** Immutable presentation metadata, independent of installed models, voice
 * selection, download state and favorites. Rebuild only for a new catalog or
 * interface language; keep searches and list rows cheap. */
internal class LanguagePickerIndex(
    languages: List<IndexLanguage>, uiLanguage: String, order: Order = Order.CATALOG
) {
    enum class Order { CATALOG, DISPLAY, LOCALIZED }
    class Row(val language: IndexLanguage, val title: String, uiLanguage: String) {
        val id get() = language.id
        private val native by lazy(LazyThreadSafetyMode.PUBLICATION) { nativeLanguageName(language) }
        val subtitle: String? by lazy(LazyThreadSafetyMode.PUBLICATION) {
            (if (uiLanguage == "ru") language.english else native)
                .takeUnless { it.equals(title, ignoreCase = true) }
        }
        internal val searchNames: List<String> by lazy(LazyThreadSafetyMode.PUBLICATION) {
            listOf(language.id, language.russian, language.english, native, title).map(::normalize)
        }
    }
    data class Groups(val favorites: List<Row>, val others: List<Row>) {
        val isEmpty get() = favorites.isEmpty() && others.isEmpty()
    }

    val rows: List<Row>

    init {
        val localized = languages.map { language ->
            val title = UiStrings.languageName(language.id, language.russian, language.english, uiLanguage)
            Row(language, title, uiLanguage)
        }
        rows = when (order) {
            Order.CATALOG -> localized
            Order.DISPLAY -> localized.sortedBy { it.title }
            Order.LOCALIZED -> {
                val collator = Collator.getInstance(Locale.forLanguageTag(uiLanguage))
                localized.sortedWith { a,b -> collator.compare(a.title,b.title) }
            }
        }
    }

    /** Optional idle warmup; a first empty search never needs to normalize every row. */
    fun prepareSearch() { rows.forEach { it.searchNames } }

    fun matches(query: String): List<Row> {
        val term = normalize(query.trim())
        return if (term.isEmpty()) rows else rows.filter { row -> row.searchNames.any { it.contains(term) } }
    }

    /** Stable order within each tier. A code is more specific than a substring
     * of an unrelated name, even if the unrelated language is a favorite. */
    fun rankedMatches(query: String): List<Row> {
        val term = normalize(query.trim()).replace('_', '-')
        if (term.isEmpty()) return rows
        if ('-' in term) {
            rows.firstOrNull { it.id.equals(term, ignoreCase = true) }?.let { return listOf(it) }
            // Accept regional language tags pasted from system settings, while
            // keeping catalog variants such as sr-Latn distinct from sr.
            if (regionalTag.matches(term)) {
                val regional = term.substringBeforeLast('-')
                rows.firstOrNull { it.id.equals(regional, ignoreCase = true) }?.let { return listOf(it) }
            }
        }
        val exact = ArrayList<Row>()
        val prefix = ArrayList<Row>()
        val other = ArrayList<Row>()
        for (row in rows) {
            val names = row.searchNames
            when {
                row.id.equals(term, ignoreCase = true) -> exact.add(0, row)
                term in names -> exact.add(row)
                names.any { it.startsWith(term) } -> prefix.add(row)
                names.any { it.contains(term) } -> other.add(row)
            }
        }
        return exact.apply { addAll(prefix); addAll(other) }
    }

    fun sections(query: String, favoriteIDs: Set<String>): Groups =
        if (query.isBlank()) groups(query, favoriteIDs) else Groups(emptyList(), rankedMatches(query))

    fun groups(query: String, favoriteIDs: Set<String>): Groups {
        val favorites = ArrayList<Row>()
        val others = ArrayList<Row>()
        for (row in matches(query)) {
            if (row.id in favoriteIDs) favorites.add(row) else others.add(row)
        }
        return Groups(favorites, others)
    }

    companion object {
        private val regionalTag = Regex("[a-z]{2,3}(?:-[a-z]{4})?-(?:[a-z]{2}|[0-9]{3})")
        private val marks = Regex("\\p{M}+")
        private fun normalize(value: String) = Normalizer.normalize(value, Normalizer.Form.NFD)
            .replace(marks, "").lowercase(Locale.ROOT)
    }
}

internal fun languageRowSubtitle(language: IndexLanguage, uiLanguage: String, primary: String): String? {
    val secondary = if (uiLanguage == "ru") language.english else nativeLanguageName(language)
    return secondary.takeUnless { it.equals(primary, ignoreCase = true) }
}

private fun nativeLanguageName(language: IndexLanguage): String {
    val locale = Locale.forLanguageTag(language.id)
    return locale.getDisplayLanguage(locale).takeIf { it.isNotBlank() && it != language.id } ?: language.english
}

/** Keep only a small bounded cache across reopening sheets. Build outside the
 * lock so a background warmup never makes the UI wait for initialization. */
internal object LanguagePickerIndexCache {
    private data class Key(val languages: List<IndexLanguage>, val ui: String, val order: LanguagePickerIndex.Order)
    private val cache = LinkedHashMap<Key, LanguagePickerIndex>(12, 0.75f, true)
    fun index(languages: List<IndexLanguage>, ui: String,
              order: LanguagePickerIndex.Order = LanguagePickerIndex.Order.CATALOG): LanguagePickerIndex {
        val key = Key(languages, ui, order)
        synchronized(cache) { cache[key]?.let { return it } }
        val requested = LanguagePickerIndex(languages, ui, order)
        return synchronized(cache) {
            cache[key] ?: requested.also {
                cache[key] = it
                if (cache.size > 12) cache.remove(cache.keys.first())
            }
        }
    }
}
