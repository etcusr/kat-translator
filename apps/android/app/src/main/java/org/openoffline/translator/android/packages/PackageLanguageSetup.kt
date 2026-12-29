package org.openoffline.translator.android.packages

/** User language scope is independent of model files; multilingual weights appear once.
 * Several "own" languages are allowed; every own language pairs with every target. */
data class PackageLanguageSetup(
    val primaryId: String,
    val targetIds: List<String>,
    val recognition: Boolean = true,
    val speech: Boolean = true,
    val extraPrimaryIds: List<String> = emptyList(),
) {
    val primaryIds: List<String> get() = (listOf(primaryId) + extraPrimaryIds).distinct()
    val languages: List<String> get() = (primaryIds + targetIds).distinct()
    val pairs: List<Pair<String, String>> get() = primaryIds.flatMap { p -> targetIds.filter { it !in primaryIds }.map { p to it } }
    fun withActivePair(source: String, target: String): PackageLanguageSetup {
        val own = primaryIds
        // Auto is a detector setting, never a package language.
        return copy(targetIds = (targetIds + source + target).distinct().filter { it != "auto" && it !in own })
    }
    /** Only the primary-language picker may promote an existing language. When
     * the user chooses a target, exchange it with the old primary. */
    fun selectPrimary(id: String): PackageLanguageSetup {
        if (id.isBlank() || id == "auto" || id == primaryId) return this
        if (id in targetIds) {
            return copy(primaryId = id, extraPrimaryIds = extraPrimaryIds - id,
                targetIds = targetIds.map { if (it == id) primaryId else it }.distinct())
        }
        return copy(primaryId = id, extraPrimaryIds = primaryIds - id)
    }

    fun toggleOwn(id: String): PackageLanguageSetup {
        if (id.isBlank() || id == "auto" || id == primaryId) return this
        val extras = if (id in extraPrimaryIds) extraPrimaryIds - id else extraPrimaryIds + id
        return copy(extraPrimaryIds = extras, targetIds = targetIds - id)
    }

    /** Temporary package scope for a repair request only. Never persist it as
     * the user's setup, and never replace the active pair with this projection. */
    fun forPairDownload(source:String,target:String):PackageLanguageSetup {
        if(source==target || source=="auto" || target=="auto")return this
        val extras=primaryIds.filter{it!=source && it!=target}
        return copy(primaryId=source,extraPrimaryIds=extras,
            targetIds=(listOf(target)+targetIds).distinct().filter{it!=source && it !in extras})
    }


    fun plan(
        catalog: List<OfflinePackage>,
        selectedVoices: Map<String, String> = emptyMap(),
        translationId: String = AUTO_COMPACT,
        installedIDs: Set<String> = emptySet(),
        recognitionChoice: String = "automatic",
        onlineOnly: Boolean = false,
        automaticRecognition: Boolean = recognitionChoice == "automatic",
    ): PackageSetupPlan {
        val selected = linkedMapOf<String, OfflinePackage>()
        val available = catalog.filter { it.unavailableReason == null || it.id in installedIDs }
        fun byId(id: String) = available.firstOrNull { it.id == id && it.category == PackageCategory.TRANSLATION }
        val explicit = byId(translationId)
        val missingTranslation = mutableListOf<String>()
        // The plan is valid when some translation package exists for the setup.
        val translation: OfflinePackage?
        when {
            onlineOnly -> translation = null
            translationId == AUTO_STRONG || translationId == AUTO_COMPACT || explicit?.backend=="vox" -> {
                val vox = byId(PackageCatalog.VOX_ID)
                val uncovered = pairs.filterNot { (a, b) ->
                    val covered = vox != null && vox.supports(a) && vox.supports(b)
                    if (covered) selected[vox!!.id] = vox
                    covered
                }
                val fallback = byId(PackageCatalog.INDEX_ID)
                if (uncovered.isNotEmpty()) fallback?.let { selected[it.id] = it }
                missingTranslation += uncovered.flatMap { listOf(it.first, it.second) }.filter { fallback?.supports(it) != true }
                translation = selected.values.firstOrNull { it.category == PackageCategory.TRANSLATION }
            }
            else -> {
                translation = explicit
                missingTranslation += languages.filter { explicit?.supports(it) != true }
                explicit?.let { selected[it.id] = it }
            }
        }
        val missingRecognition = mutableListOf<String>()
        val missingSpeech = mutableListOf<String>()
        for (language in languages) {
            if (recognition && recognitionChoice != "system") {
                val id = requireNotNull(RecognitionRouting.compatibleId(available, language, recognitionChoice,
                    translationId, languages, installedIDs, automaticRecognition))
                val model = RecognitionRouting.recommended(available, language, id)
                if (model == null) missingRecognition += language else selected[model.id] = model
            }
            if (speech) {
                val voice = PackageVoiceDefaults.resolve(available, language, selectedVoices[language]) { it.id in installedIDs }
                if (voice == null) missingSpeech += language else selected[voice.id] = voice
            }
        }
        return PackageSetupPlan(selected.values.toList(), missingTranslation.distinct(), missingRecognition, missingSpeech,
            pairs.isNotEmpty() && primaryId.isNotBlank() && (onlineOnly || translation != null) && missingTranslation.isEmpty())
    }

    companion object {
        /** Both profiles prefer VoxNexus. The distinction still matters to speech recognition. */
        const val AUTO_STRONG = "auto:strong"
        const val AUTO_COMPACT = "auto:compact"
    }
}

data class PackageSetupPlan(
    val packages: List<OfflinePackage>,
    val missingTranslation: List<String>,
    val missingRecognition: List<String>,
    val missingSpeech: List<String>,
    val isValid: Boolean,
) {
    val ids: List<String> get() = packages.map { it.id }
    fun summary(states: Map<String, PackageStatus>): PackageSetupProgress {
        val total = packages.sumOf { it.downloadBytes }
        val received = packages.sumOf { pack ->
            val status = states[pack.id]
            if (status?.phase == PackagePhase.INSTALLED) pack.downloadBytes
            else (status?.downloadedBytes ?: 0L).coerceIn(0, pack.downloadBytes)
        }
        return PackageSetupProgress(total, received,
            isValid && packages.all { states[it.id]?.phase == PackagePhase.INSTALLED },
            packages.any { states[it.id]?.busy == true },
            packages.filter { states[it.id]?.phase == PackagePhase.ERROR }.map { it.id })
    }
}

data class PackageSetupProgress(val totalBytes: Long, val receivedBytes: Long, val ready: Boolean, val busy: Boolean, val failedIds: List<String>) {
    val remainingBytes: Long get() = totalBytes - receivedBytes
    val fraction: Float get() = if (totalBytes == 0L) 0f else (receivedBytes.toDouble() / totalBytes).toFloat()
}

/** Same selected-voice-per-language rule as language setup, including shared multilingual files. */
object PackageVoiceDownloads {
    fun plan(
        catalog: List<OfflinePackage>,
        selectedVoices: Map<String, String> = emptyMap(),
        installedIDs: Set<String> = emptySet(),
    ): PackageSetupPlan {
        val byLanguage = linkedMapOf<String, MutableList<OfflinePackage>>()
        for (voice in catalog) {
            if (voice.category != PackageCategory.VOICE) continue
            for (language in voice.languages) byLanguage.getOrPut(language) { mutableListOf() }.add(voice)
        }
        val missing = mutableListOf<String>()
        val selected = byLanguage.mapNotNull { (language, candidates) ->
            PackageVoiceDefaults.resolve(candidates, language, selectedVoices[language]) { it.id in installedIDs }
                .also { if (it == null) missing += language }
        }.distinctBy { it.id }
        return PackageSetupPlan(selected, emptyList(), emptyList(), missing, selected.isNotEmpty())
    }
}

/** Prefer an installed voice until the default is ready, so upgrades keep working offline. */
object PackageVoiceDefaults {
    const val ENGLISH = "vits-piper-en_US-lessac-medium"
    const val RUSSIAN = "vits-piper-ru_RU-irina-medium"

    fun preferred(
        candidates: List<OfflinePackage>,
        language: String,
        installed: (OfflinePackage) -> Boolean = { false },
    ): OfflinePackage? = resolve(candidates, language, null, installed)

    /** Keep a supported manual choice even if its files need downloading again.
     * A stale ID or an unavailable backend cannot synthesize, even with an old receipt. */
    fun resolve(
        candidates: List<OfflinePackage>,
        language: String,
        selectedId: String?,
        installed: (OfflinePackage) -> Boolean = { false },
    ): OfflinePackage? {
        val usable = candidates.filter {
            it.category == PackageCategory.VOICE && it.unavailableReason == null && it.supports(language)
        }
        if (selectedId != null) usable.firstOrNull { it.id == selectedId }?.let { return it }
        val options = usable.filter(installed).ifEmpty { usable }
        val preferred = when (language) {
            "ru" -> options.firstOrNull { it.id == RUSSIAN }
            "en" -> options.firstOrNull { it.id == ENGLISH }
            "th" -> options.firstOrNull { it.id == "wayu-prosody" }
                ?: options.firstOrNull { it.id == "makham-female" }
            else -> null
        }
        // The small language-specific voices start faster than the shared synthesizer.
        return preferred ?: options.firstOrNull { it.backend == "piper" } ?: options.firstOrNull()
    }
}
