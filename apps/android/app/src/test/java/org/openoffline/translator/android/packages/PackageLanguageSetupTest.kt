package org.openoffline.translator.android.packages

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.android.initialSetupLanguage
import java.io.File
import java.util.Locale

class PackageLanguageSetupTest {
    private fun catalog(): List<OfflinePackage> {
        var root = File(requireNotNull(System.getProperty("user.dir")))
        while (!File(root, "assets/catalogs/models.json").exists()) root = root.parentFile ?: error("Repository root not found")
        return PackageCatalog.load { File(root, "assets/catalogs/$it").readText() }
    }

    @Test fun primaryLanguageStartsWithDeviceAndSavedChoiceWinsAfterLocaleChange() {
        assertEquals("es", initialSetupLanguage(null, Locale.forLanguageTag("es-MX")))
        assertEquals("sr-Latn", initialSetupLanguage(null, Locale.forLanguageTag("sr-Latn-RS")))
        assertEquals("no", initialSetupLanguage(null, Locale.forLanguageTag("nb-NO")))
        assertEquals("nn", initialSetupLanguage(null, Locale.forLanguageTag("nn-NO")))
        assertEquals("tl", initialSetupLanguage(null, Locale.forLanguageTag("fil-PH")))
        assertEquals("he", initialSetupLanguage(null, Locale.forLanguageTag("iw-IL")))
        assertEquals("id", initialSetupLanguage(null, Locale.forLanguageTag("in-ID")))
        assertEquals("yi", initialSetupLanguage(null, Locale.forLanguageTag("ji")))
        assertEquals("de", initialSetupLanguage(null, Locale.ROOT, Locale.GERMAN, Locale.ENGLISH))
        assertEquals("de", initialSetupLanguage("de", Locale.forLanguageTag("es-MX")))
        assertEquals("es", initialSetupLanguage("auto", Locale.forLanguageTag("es-MX")))
        assertEquals("en", initialSetupLanguage(null, Locale.ROOT))
    }

    @Test fun onlyExplicitSelectionChangesPrimaryAndKeepsOtherLanguages() {
        val old = PackageLanguageSetup("ru", listOf("en", "fr"), extraPrimaryIds = listOf("de", "es"))
        assertEquals(old, old.toggleOwn("ru"))
        assertEquals(old, old.selectPrimary("auto"))
        assertEquals(old, old.toggleOwn("es").toggleOwn("es"))
        val promoted = old.selectPrimary("de")
        assertEquals(listOf("de", "es"), promoted.primaryIds)
        assertEquals(old.targetIds, promoted.targetIds)
        assertFalse("ru" in promoted.languages)
        val swapped = promoted.selectPrimary("fr")
        assertEquals(listOf("fr", "es"), swapped.primaryIds)
        assertEquals(listOf("en", "de"), swapped.targetIds)
        assertEquals(listOf("ja", "es"), swapped.selectPrimary("ja").primaryIds)
        val first = PackageLanguageSetup("ru", listOf("en"))
        assertEquals(PackageLanguageSetup("en", listOf("ru")), first.selectPrimary("en"))
        assertEquals(first, first.selectPrimary("fi").selectPrimary("es").selectPrimary("ru"))
    }

    @Test fun repairSetupPreservesTheCurrentPairAndPreviouslySelectedLanguages() {
        val old=PackageLanguageSetup("ru",listOf("en","fr"),extraPrimaryIds=listOf("de"))
        val plan=old.forPairDownload("fr","de")
        assertEquals("fr",plan.primaryId)
        assertEquals("de",plan.targetIds.first())
        assertTrue(plan.languages.containsAll(old.languages))
        assertTrue(("fr" to "de") in plan.pairs)
        assertEquals(old,old.forPairDownload("auto","de"))
        assertEquals("ru", old.primaryId)
        assertEquals(listOf("ru", "de"), old.primaryIds)
        assertEquals(listOf("en", "fr"), old.targetIds)
    }
    @Test fun bundledVoxUsesOneRecognizerAndBothVoicesWithoutDownloadingIndex() {
        val catalog=catalog()+PackageCatalog.voxPackage
        val setup=PackageLanguageSetup("ru",listOf("en"))
        val plan=setup.plan(catalog,translationId=PackageLanguageSetup.AUTO_COMPACT,recognitionChoice="whisper")
        assertTrue(plan.isValid)
        assertEquals(listOf("vox"),plan.packages.filter { it.category==PackageCategory.TRANSLATION }.map { it.backend })
        assertEquals(1,plan.packages.count { it.backend=="whisper" })
        assertEquals(2,plan.packages.count { it.category==PackageCategory.VOICE })
        val online=setup.plan(catalog,recognitionChoice="whisper",onlineOnly=true)
        assertTrue(online.isValid)
        assertEquals(plan.ids.filterNot { it==PackageCatalog.VOX_ID }.toSet(),online.ids.toSet())
        val extended=setup.copy(targetIds=listOf("en","uk")).plan(catalog,translationId=PackageCatalog.VOX_ID)
        assertTrue(extended.isValid)
        assertTrue(extended.ids.contains(PackageCatalog.VOX_ID))
        // A mixed list needs Index for the languages outside VoxNexus.
        assertEquals(setOf("vox", "index"), extended.packages.filter { it.category == PackageCategory.TRANSLATION }.map { it.backend }.toSet())
    }

    @Test fun automaticWhisperKeepsLanguagesOnlyAvailableInTiny() {
        val catalog=catalog()
        val extras=listOf("ky","or","ku","arz","ary","apc","sr-Latn","ckb","uz-Cyrl")
        val setup=PackageLanguageSetup("en",extras,speech=false)
        val automatic=setup.plan(catalog,recognitionChoice="whisper",automaticRecognition=true)
        assertTrue(automatic.missingRecognition.toString(),automatic.missingRecognition.isEmpty())
        for(language in extras) {
            assertTrue(language,automatic.packages.any { it.backend=="tinyasr" && it.supports(language) })
        }
        val manual=setup.plan(catalog,recognitionChoice="whisper")
        assertEquals(extras,manual.missingRecognition)
    }

    @Test fun retiredReceiptsNeverBecomeRoutesOrDownloads() {
        val old = setOf("opus-tc-big-zle-de-int8", "opus-mt-tiny-en-ru-int8", "opus-mt-big-en-zle-int8")
        val packages = catalog() + PackageCatalog.voxPackage
        assertEquals(setOf("vox","index"), packages.filter { it.category == PackageCategory.TRANSLATION }.map { it.backend }.toSet())
        for (id in old) {
            assertFalse(PackageLanguageSetup("ru", listOf("en"), false, false).plan(packages, translationId = id, installedIDs = old).isValid)
        }
        val ru = PackageLanguageSetup("ru", listOf("en"), false, false)
        assertEquals(listOf(PackageCatalog.VOX_ID), ru.plan(packages, installedIDs = old).ids)
        assertEquals(listOf(PackageCatalog.INDEX_ID), ru.plan(catalog(), installedIDs = old).ids)
        for (profile in listOf(PackageLanguageSetup.AUTO_STRONG, PackageLanguageSetup.AUTO_COMPACT)) {
            assertEquals(listOf(PackageCatalog.VOX_ID), ru.plan(packages, translationId = profile).ids)
            assertEquals(listOf(PackageCatalog.INDEX_ID), ru.plan(catalog(), translationId = profile).ids)
            assertEquals(listOf(PackageCatalog.INDEX_ID), ru.copy(targetIds = listOf("fi")).plan(packages, translationId = profile).ids)
            assertEquals(setOf(PackageCatalog.VOX_ID, PackageCatalog.INDEX_ID),
                ru.copy(targetIds = listOf("fi", "en")).plan(packages, translationId = profile).ids.toSet())
        }
        assertEquals(listOf(PackageCatalog.INDEX_ID), ru.plan(packages, translationId = PackageCatalog.INDEX_ID).ids)
        assertEquals(listOf(PackageCatalog.INDEX_ID), ru.copy(targetIds = listOf("fi")).plan(packages).ids)
        val mixed = ru.copy(targetIds = listOf("en", "fi")).plan(packages)
        assertEquals(setOf(PackageCatalog.INDEX_ID, PackageCatalog.VOX_ID), mixed.ids.toSet())
        val online = ru.copy(targetIds = listOf("ban"))
        assertFalse(online.plan(packages).isValid)
        assertTrue(online.plan(packages, onlineOnly = true).isValid)
        assertTrue(online.plan(packages, onlineOnly = true).ids.isEmpty())
    }

    @Test fun sharedRecognitionAndVoiceWeightsAppearOnceAcrossLanguages() {
        val catalog = catalog()
        val shared = catalog.single { it.backend == "supertonic" }
        val plan = PackageLanguageSetup("ru", listOf("en", "de", "en")).plan(catalog,
            mapOf("ru" to shared.id, "en" to shared.id, "de" to shared.id), translationId = PackageCatalog.INDEX_ID)
        assertTrue(plan.isValid)
        assertEquals(listOf("index", "gigaam", "supertonic", "parakeet", "whisper"), plan.packages.map { it.backend })
        assertTrue(plan.missingRecognition.isEmpty())
        assertTrue(plan.missingSpeech.isEmpty())
    }

    @Test fun disabledFeaturesAndDuplicateLanguageCannotCreateAFalseValidSetup() {
        val catalog = catalog()
        val plan = PackageLanguageSetup("ru", listOf("en"), false, false).plan(catalog)
        assertEquals(listOf(PackageCatalog.INDEX_ID), plan.ids)
        assertFalse(PackageLanguageSetup("ru", listOf("ru")).plan(catalog).isValid)
        assertFalse(PackageLanguageSetup("invalid", listOf("en")).plan(catalog).isValid)
    }

    @Test fun movingLastTargetIntoOwnLanguagesLeavesNoDirectionEvenOnlineOrWithIndex() {
        val catalog = catalog() + PackageCatalog.voxPackage
        val ownOnly = PackageLanguageSetup("ru", emptyList(), extraPrimaryIds = listOf("en"))
        for (setup in listOf(ownOnly, ownOnly.copy(targetIds = listOf("ru", "en")))) {
            assertFalse(setup.plan(catalog, onlineOnly = true).isValid)
            assertFalse(setup.plan(catalog, translationId = PackageCatalog.INDEX_ID).isValid)
        }
        val repaired = ownOnly.forPairDownload("ru", "en")
        assertTrue(repaired.plan(catalog, onlineOnly = true).isValid)
        assertTrue(repaired.plan(catalog, translationId = PackageCatalog.INDEX_ID).isValid)
    }

    @Test fun availableVoicesFallbackAndMissingCapabilitiesAreReported() {
        val catalog = catalog()
        val noVoices = catalog.filter { it.category != PackageCategory.VOICE }
        val plan = PackageLanguageSetup("ru", listOf("en")).plan(noVoices)
        assertEquals(listOf("ru", "en"), plan.missingSpeech)
        assertTrue(plan.isValid) // Voice limitations are visible without preventing text translation.
        val fallback = PackageLanguageSetup("ru", listOf("en")).plan(catalog, mapOf("en" to "retired-voice"))
        assertTrue(fallback.packages.any { it.category == PackageCategory.VOICE && it.supports("en") })
    }

    @Test fun progressUsesUniqueVerifiedPackagesAndClampsPartialBytes() {
        val plan = PackageLanguageSetup("ru", listOf("en"), false, false).plan(catalog())
        val id = plan.ids.single()
        val total = plan.packages.single().downloadBytes
        val half = plan.summary(mapOf(id to PackageStatus(PackagePhase.PAUSED, total / 2, total)))
        assertEquals(total - total / 2, half.remainingBytes)
        assertFalse(half.ready)
        val checking = plan.summary(mapOf(id to PackageStatus(PackagePhase.VERIFYING, total + 1, total)))
        assertEquals(total, checking.receivedBytes)
        assertFalse(checking.ready)
        assertTrue(checking.busy)
        assertTrue(plan.summary(mapOf(id to PackageStatus(PackagePhase.INSTALLED))).ready)
        assertEquals(listOf(id), plan.summary(mapOf(id to PackageStatus(PackagePhase.ERROR))).failedIds)
    }

    @Test fun activePairExtendsSavedSetupWithoutDuplicateDownloads() {
        val setup = PackageLanguageSetup("ru", listOf("en")).withActivePair("de", "ru")
        assertEquals(listOf("ru", "en", "de"), setup.languages)
    }

    @Test fun detectionIsNotAThirdLanguageOrAnIndexDownload() {
        val setup = PackageLanguageSetup("ru", listOf("en"))
        val detected = setup.withActivePair("auto", "en")
        assertEquals(setup, detected)
        val plan = detected.plan(catalog() + PackageCatalog.voxPackage)
        assertTrue(plan.isValid)
        assertFalse(PackageCatalog.INDEX_ID in plan.ids)
        assertEquals(listOf("ru", "en", "de"), setup.withActivePair("auto", "de").languages)
    }

    @Test fun preferFastVoicesAndKeepExplicitAndInstalledChoices() {
        val catalog = catalog()
        val shared = catalog.single { it.backend == "supertonic" }
        val lessac = catalog.single { "lessac" in it.id }
        val irina = catalog.single { "irina" in it.id }
        val denis = catalog.single { "denis" in it.id }
        val setup = PackageLanguageSetup("ru", listOf("en"), recognition = false)
        val defaults = setup.plan(catalog)
        assertEquals(listOf(irina.id, lessac.id),
            defaults.packages.filter { it.category == PackageCategory.VOICE }.map { it.id })
        val both = mapOf("ru" to shared.id, "en" to shared.id)
        assertEquals(listOf(shared.id), setup.plan(catalog, both, installedIDs = defaults.ids.toSet())
            .packages.filter { it.category == PackageCategory.VOICE }.map { it.id })
        assertEquals(listOf(shared.id), setup.plan(catalog, installedIDs = setOf(shared.id))
            .packages.filter { it.category == PackageCategory.VOICE }.map { it.id })
        val saved = setup.plan(catalog, mapOf("ru" to denis.id), installedIDs = setOf(irina.id, denis.id))
        assertEquals(denis.id, saved.packages.first { it.category == PackageCategory.VOICE }.id)
        val upgrade = setup.plan(catalog, installedIDs = setOf(denis.id))
        assertEquals(denis.id, upgrade.packages.first { it.category == PackageCategory.VOICE }.id)
        for ((language, fast) in mapOf("ru" to irina, "en" to lessac)) {
            val options = catalog.filter { it.category == PackageCategory.VOICE &&
                it.supports(language) && it.unavailableReason == null }.reversed()
            val alternate = options.single { it.backend == "piper" && it != fast }
            assertEquals(fast, PackageVoiceDefaults.preferred(options, language))
            assertEquals(fast, PackageVoiceDefaults.preferred(options, language) { true })
            assertEquals(alternate, PackageVoiceDefaults.preferred(options, language) { it != fast })
            assertEquals(shared, PackageVoiceDefaults.preferred(options, language) { it == shared })
        }
        val downloads = PackageVoiceDownloads.plan(catalog).ids
        assertTrue(downloads.containsAll(listOf(irina.id, lessac.id, shared.id)))
        assertFalse(denis.id in downloads)
        assertEquals(1, downloads.count { it == shared.id })
    }

    @Test fun everyLanguageWithOneAvailableVoiceKeepsIt() {
        val voices = catalog().filter { it.category == PackageCategory.VOICE && it.unavailableReason == null }
        val languages = voices.flatMap { it.languages }.toSet()
        assertTrue(languages.size >= 100)
        val thai = voices.filter { it.supports("th") }
        assertEquals(setOf("wayu", "makham"), thai.map { it.backend }.toSet())
        assertEquals("wayu", PackageVoiceDefaults.preferred(thai, "th")?.backend)
        for (language in languages - setOf("ru", "en", "th")) {
            val options = voices.filter { it.supports(language) }
            assertEquals(language, options.single(), PackageVoiceDefaults.preferred(options, language))
        }
    }

    @Test fun allVoicePlanDeduplicatesModelsAndHonorsSelectedVoice() {
        val catalog = catalog()
        val lessac = catalog.first { it.id.contains("lessac") }
        val plan = PackageVoiceDownloads.plan(catalog, mapOf("en" to lessac.id))
        assertTrue(lessac.id in plan.ids)
        assertEquals(plan.ids.distinct(), plan.ids)
        assertTrue(plan.packages.all { it.category == PackageCategory.VOICE && it.unavailableReason == null })
    }

    @Test fun staleVoiceChoicesUseTheSameInstalledFallbackForSpeechAndBothDownloadPlans() {
        val catalog = catalog()
        val irina = catalog.single { it.id == PackageVoiceDefaults.RUSSIAN }
        val denis = catalog.single { "denis" in it.id }
        val lessac = catalog.single { it.id == PackageVoiceDefaults.ENGLISH }
        val vox = PackageCatalog.voxPackage
        val setup = PackageLanguageSetup("ru", listOf("en"), recognition = false)
        val installed = setOf(denis.id, lessac.id, vox.id)
        val choices = listOf(irina, denis, lessac, vox)
        for (stale in listOf("retired", lessac.id, vox.id)) {
            val saved = mapOf("ru" to stale)
            assertEquals(denis, PackageVoiceDefaults.resolve(choices, "ru", stale) { it.id in installed })
            assertEquals(listOf(denis.id, lessac.id), PackageVoiceDownloads.plan(choices, saved, installed).ids)
            assertEquals(listOf(vox.id, denis.id, lessac.id), setup.plan(choices, saved, installedIDs = installed).ids)
        }
        // A valid explicit choice must still be offered for re-download.
        val saved = mapOf("ru" to irina.id)
        assertEquals(irina, PackageVoiceDefaults.resolve(choices, "ru", irina.id) { it.id in installed })
        assertEquals(listOf(irina.id, lessac.id), PackageVoiceDownloads.plan(choices, saved, installed).ids)
    }

    @Test fun installedButUnavailableVoiceCannotMakeTheLanguageReady() {
        val catalog = catalog()
        val irina = catalog.single { it.id == PackageVoiceDefaults.RUSSIAN }
        val blocked = irina.copy(unavailableReason = "Unsupported backend")
        val denis = catalog.single { "denis" in it.id }
        val lessac = catalog.single { it.id == PackageVoiceDefaults.ENGLISH }
        val vox = PackageCatalog.voxPackage
        val installed = setOf(irina.id, lessac.id, vox.id)
        val saved = mapOf("ru" to irina.id)
        val setup = PackageLanguageSetup("ru", listOf("en"), recognition = false)
        val choices = listOf(blocked, lessac, vox)
        assertNull(PackageVoiceDefaults.resolve(choices, "ru", irina.id) { it.id in installed })
        assertEquals(listOf("ru"), setup.plan(choices, saved, installedIDs = installed).missingSpeech)
        assertEquals(listOf("ru"), PackageVoiceDownloads.plan(choices, saved, installed).missingSpeech)
        val plan = setup.plan(choices + denis, saved, installedIDs = installed)
        assertEquals(listOf(vox.id, denis.id, lessac.id), plan.ids)
        assertFalse(plan.summary(installed.associateWith { PackageStatus(PackagePhase.INSTALLED) }).ready)
        assertEquals(denis, PackageVoiceDefaults.resolve(choices + denis, "ru", irina.id) { it.id in installed })
        assertEquals(irina, PackageVoiceDefaults.resolve(listOf(irina, denis), "ru", saved["ru"]) { true })
    }

    @Test fun packageMessagesFollowInterfaceLanguageAndKeepTechnicalDetails() {
        assertEquals("Importing file", PackageMessages.display("Импорт файла", false))
        assertEquals("Импорт файла", PackageMessages.display("Импорт файла", true))
        assertEquals("Server returned HTTP 429", PackageMessages.display("Сервер вернул HTTP 429", false))
        assertEquals("Not enough free space. Need another 123 MB", PackageMessages.display("Недостаточно свободного места. Нужно ещё 123 МБ", false))
        assertEquals("EACCES /package/file", PackageMessages.display("EACCES /package/file", false))
        assertNull(PackageMessages.display(null, false))
    }
}
