package org.openoffline.translator.android.packages

import org.openoffline.translator.inference.TinySpeechPack

/** One policy for preparation, live phrases, complete recordings, imports and the setup sheet. */
object RecognitionRouting {
    const val ECONOMY = "tinyasr"
    const val CLASSIC = "classic"
    val preferences = setOf("automatic", CLASSIC, ECONOMY, "system", "whisper")

    /** RU/UK verified preview after explicit download: compared on the 137-case corpus.
     * Prefer quality over TinyASR speed when guard/fallback is available. Preserve installed GigaAM
     * and Parakeet specialization and explicit manual choice. Language choice is not audio LID. */
    val fluidAutoLanguages = setOf("ru", "uk")
    /** Voice uses the request's effective fixed language, not the Text tab's stored Auto choice.
     * Only the separate two-language Whisper LID request passes `auto`. */
    fun isFixedVoiceRequest(mode:String, requestedSource:String):Boolean =
        mode=="voice" && requestedSource!="auto"
    val whisperIds = listOf("whisper-large-v3-turbo-q8_0", "whisper-large-v3-turbo-f16")
    fun fluidAutoCandidate(request:String, language:String, singleDirection:Boolean, capable:Boolean,
                           verifiedFluid:Boolean, baselineId:String?, baselineInstalled:Boolean):Boolean =
        request=="automatic" && language in fluidAutoLanguages && singleDirection && capable && verifiedFluid &&
            (baselineId in whisperIds || baselineId?.startsWith("asr-tinyasr-")==true || !baselineInstalled)

    /** Long requests cannot reach Fluid. Prefer an already verified Whisper, never queue a download. */
    fun fluidLongFallback(installed:Set<String>,baselineId:String?=null):String? =
        whisperIds.firstOrNull { it in installed } ?: baselineId?.takeIf { it!=FluidExperimentPackage.ID && it in installed }

    /** For uncertain short Fluid output, prefer the existing compatible compact/specialized baseline. */
    fun fluidReviewFallback(installed:Set<String>,baselineId:String?):String? =
        baselineId?.takeIf { it!=FluidExperimentPackage.ID && it in installed } ?: whisperIds.firstOrNull { it in installed }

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
        (request == "automatic" && (translationId == PackageLanguageSetup.AUTO_COMPACT || translationId == PackageCatalog.VOX_ID))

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

    /** Runtime only. A shared pack still minimizes the setup download, but an existing
     * English pack can decode a recording while that shared pack is absent. */
    fun installedFallback(catalog: List<OfflinePackage>, language: String, preferred: String,
                          compact: String?, allowFullWhisper: Boolean, installed: (String) -> Boolean): String? {
        val candidates = buildList {
            if (preferred in whisperIds) add(whisperIds.first())
            compact?.let(::add)
            if (language == "en") TinySpeechPack.entries.filter { language in it.languages }.forEach { add(it.id) }
            add(requiredId("auto"))
            add(requiredId(language))
            if (allowFullWhisper) addAll(whisperIds)
        }
        return candidates.distinct().firstOrNull { id ->
            id != preferred && installed(id) && recommended(catalog, language, id) != null
        }
    }

    fun recommended(catalog: List<OfflinePackage>, language: String, id: String = requiredId(language)): OfflinePackage? {
        return catalog.firstOrNull { it.id == id && it.category == PackageCategory.RECOGNITION &&
            (language != "auto" || (it.backend != ECONOMY && it.backend != FluidExperimentPackage.BACKEND)) && (language == "auto" || it.supports(language)) &&
            it.unavailableReason == null }
    }
}
