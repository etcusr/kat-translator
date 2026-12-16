package org.openoffline.translator.android.packages

import org.openoffline.translator.inference.TinySpeechPack

/** One policy for preparation, live phrases, complete recordings, imports and the setup sheet. */
object RecognitionRouting {
    const val ECONOMY = "tinyasr"
    const val CLASSIC = "classic"
    val preferences = setOf("automatic", CLASSIC, ECONOMY, "system", "whisper")

    fun requiredId(language: String): String = when (language) {
        "ru" -> "gigaam-v3-int8"
        "en" -> "parakeet-v2-en-int8"
        else -> "whisper-large-v3-turbo-q8_0"
    }

    /** Legacy setups remain usable without a mandatory download after an update. */
    fun restoredChoice(request: String, selectedId: String?, legacy: Boolean): String = when {
        request != "automatic" -> request
        selectedId != null -> selectedId
        legacy -> CLASSIC
        else -> request
    }

    fun economy(request: String, translationId: String) = request == ECONOMY ||
        (request == "automatic" && (translationId == PackageLanguageSetup.AUTO_COMPACT ||
            translationId == PackageCatalog.TINY_ID))

    fun resolveId(language: String, request: String, translationId: String, languages: List<String>,
                  installed: Set<String>): String? {
        if (request == "system") return null
        if (request == "whisper") return requiredId("auto")
        if (request !in preferences) return request // A specific model was selected in Models.
        if (economy(request, translationId)) {
            val candidates = TinySpeechPack.entries.filter { language in it.languages }
            // English belongs to five packs. Prefer one already needed by another language.
            val shared = candidates.filter { p -> languages.any { it != language && it in p.languages } }
            val choices = shared.ifEmpty { candidates }
            (choices.firstOrNull { it.id in installed } ?: choices.firstOrNull())?.let { return it.id }
        }
        return requiredId(language)
    }

    /** Automatic selection must have a decoder for this language even on a fast device.
     * Keep an explicit model choice intact so setup can report incompatible languages. */
    fun compatibleId(catalog: List<OfflinePackage>, language: String, request: String,
                     translationId: String, languages: List<String>, installed: Set<String>,
                     automatic: Boolean): String? {
        val preferred = resolveId(language, request, translationId, languages, installed) ?: return null
        // Preserve the missing-package signal when the catalog itself is incomplete.
        if (!automatic || catalog.none { it.id==preferred && it.unavailableReason==null } ||
            recommended(catalog, language, preferred) != null) return preferred
        val compact = resolveId(language, ECONOMY, translationId, languages, installed)
        return listOfNotNull(compact, requiredId("auto"), requiredId(language)).firstOrNull {
            recommended(catalog, language, it) != null
        } ?: preferred
    }

    fun recommended(catalog: List<OfflinePackage>, language: String, id: String = requiredId(language)): OfflinePackage? {
        return catalog.firstOrNull { it.id == id && it.category == PackageCategory.RECOGNITION &&
            (language != "auto" || it.backend != ECONOMY) && (language == "auto" || it.supports(language)) &&
            it.unavailableReason == null }
    }
}
