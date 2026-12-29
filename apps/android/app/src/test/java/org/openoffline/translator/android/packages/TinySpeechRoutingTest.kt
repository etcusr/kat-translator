package org.openoffline.translator.android.packages

import java.io.File
import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.inference.TinySpeechPack

class TinySpeechRoutingTest {
    private val catalog by lazy {
        var root = File(System.getProperty("user.dir")!!)
        while (!File(root, "assets/catalogs/models.json").exists()) root = root.parentFile ?: error("No catalog")
        PackageCatalog.load { File(root, "assets/catalogs/$it").readText() }
    }
    private val setup = PackageLanguageSetup("ru", listOf("en", "uk"), speech = false)
    private val east = TinySpeechPack.EAST.id
    private val latin = TinySpeechPack.LATIN.id
    private val classic = setOf("gigaam-v3-int8", "parakeet-v2-en-int8", "whisper-large-v3-turbo-q8_0")
    private val compact = PackageLanguageSetup.AUTO_COMPACT
    private fun PackageSetupPlan.speechIds() = packages.filter { it.category == PackageCategory.RECOGNITION }.map { it.id }

    @Test fun packsAreDownloadableAndDeduplicatedAcrossBothDirections() {
        val packs = catalog.filter { it.backend == "tinyasr" }
        assertEquals(33, packs.size)
        val languages = "af ar as az ba bg bn bs cs da de el en es et fa fi fr gu he hi hr hu hy id is it ja ka kk km kn ko ku ky lo lt lv mk ml mn mr ms my nl no or pa pl pt ro ru si sk sl sq sr sv ta te tg th tr tt uk ur uz vi yue zh".split(" ").toSet() +
            setOf("arz", "ary", "apc", "ckb", "nn", "sr-Latn", "uz-Cyrl")
        assertEquals(languages, packs.flatMap { it.languages }.toSet())
        val all = PackageLanguageSetup("en", (languages - "en").toList(), speech = false)
            .plan(catalog, translationId = compact)
        assertTrue(all.isValid)
        assertTrue(all.missingRecognition.isEmpty())
        assertEquals(packs.map { it.id }.toSet(), all.speechIds().toSet())
        assertEquals(33, all.speechIds().size)
        for (pack in packs) {
            assertEquals(PackageKind.FILE, pack.kind)
            val payload = pack.parts.single()
            assertTrue(payload.remoteURL.contains("/${TinySpeechPack.fromId(pack.id).modelRevision}/models/"))
            assertTrue(pack.downloadBytes in 30_000_000L..40_000_000L)
            assertEquals(64, payload.sha256.length)
            assertEquals(pack.files.single().sha256, payload.sha256)
            for (lang in pack.languages - "en") {
                assertEquals(pack.id, RecognitionRouting.resolveId(lang, "tinyasr", PackageCatalog.INDEX_ID, listOf(lang), emptySet()))
            }
        }
        val plan = setup.plan(catalog, translationId = compact)
        assertTrue(plan.isValid)
        assertEquals(listOf(east), plan.speechIds())
        val initial = plan.packages.associate { it.id to PackageStatus(PackagePhase.INSTALLED) }
        assertEquals(33400935L, plan.summary(initial - east).remainingBytes)
        assertTrue(plan.summary(initial).ready)
        assertEquals(0L, plan.summary(initial).remainingBytes)
        assertTrue(setup.copy(recognition = false).plan(catalog, translationId = compact).speechIds().isEmpty())
    }

    @Test fun reuseEnglishAndMatchNativeDecoderNames() {
        for (pack in TinySpeechPack.entries.filter { "en" in it.languages }) {
            val installed = setOf(pack.id)
            assertEquals(pack.id, RecognitionRouting.resolveId("en", "tinyasr", compact, listOf("en", "fr"), installed))
            for (other in pack.languages - "en") {
                val plan = PackageLanguageSetup("en", listOf(other), speech = false)
                    .plan(catalog, translationId = compact, installedIDs = setOf(east))
                assertEquals(listOf(pack.id), plan.speechIds())
                assertEquals(pack.id, RecognitionRouting.resolveId("en", "tinyasr", compact, listOf("en",other), installed))
            }
        }
        val mapped = mapOf("zh" to "zh-Hans", "no" to "no-Bokmål", "nn" to "no-Nynorsk", "uz" to "uz-Latn",
            "sr-Latn" to "sr_latn", "ku" to "kmr", "ckb" to "ckb", "apc" to "ar-Levantine",
            "arz" to "ar-EG", "ary" to "ar-MA", "uz-Cyrl" to "uz-Cyrl", "yue" to "yue")
        for ((language, code) in mapped) {
            val pack = TinySpeechPack.entries.single { language in it.languages }
            assertEquals(code, pack.decoderCode(language))
        }
        assertThrows(IllegalArgumentException::class.java) { TinySpeechPack.EAST.decoderCode("zh") }
    }

    @Test fun anExistingEnglishPackCanDecodeBeforeTheSharedPackIsDownloaded() {
        val whisper = RecognitionRouting.whisperIds
        fun fallback(lang: String, available: Set<String>, full: Boolean = false) =
            RecognitionRouting.installedFallback(catalog, lang, east, east, full, available::contains)
        assertEquals(latin, fallback("en", setOf(latin)))
        assertEquals(latin, fallback("en", setOf(latin, whisper.first())))
        assertNull(fallback("ru", setOf(latin)))
        assertNull(fallback("en", setOf(whisper.last())))
        assertEquals(whisper.last(), fallback("en", setOf(whisper.last()), full = true))
        assertEquals(whisper.first(), fallback("ru", whisper.toSet(), full = true))
        assertNull(fallback("ky", whisper.toSet(), full = true))
    }

    @Test fun automaticManualAndLegacySelectionsStayDistinct() {
        val explicit = setup.copy(targetIds = listOf("en")).plan(catalog + PackageCatalog.voxPackage, translationId = PackageCatalog.VOX_ID)
        assertTrue(explicit.isValid)
        assertEquals(listOf(east), explicit.speechIds())
        assertEquals(classic, setup.plan(catalog, translationId = PackageLanguageSetup.AUTO_STRONG).speechIds().toSet())
        assertEquals(classic, setup.plan(catalog, translationId = compact, recognitionChoice = "classic").speechIds().toSet())
        assertEquals(listOf("whisper-large-v3-turbo-q8_0"),
            setup.plan(catalog, translationId = compact, recognitionChoice = "whisper").speechIds())
        assertTrue(setup.plan(catalog, translationId = compact, recognitionChoice = "system").speechIds().isEmpty())
        assertEquals(listOf(east), setup.plan(catalog, translationId = PackageCatalog.INDEX_ID, recognitionChoice = "tinyasr").speechIds())
        assertEquals("classic", RecognitionRouting.restoredChoice("automatic", null, legacy = true))
        assertEquals("automatic", RecognitionRouting.restoredChoice("automatic", null, legacy = false))
        assertEquals("gigaam-v3-int8", RecognitionRouting.restoredChoice("automatic", "gigaam-v3-int8", legacy = true))
        assertEquals("whisper", RecognitionRouting.restoredChoice("whisper", null, legacy = true))
    }

    @Test fun mixedLanguagesAndEnglishUseTheSameFilesAtRuntime() {
        val menu = PackageLanguageSetup("en", listOf("es","pt","fr","de","ja","ca"), speech = false)
        val plan = menu.plan(catalog, translationId = compact, installedIDs = setOf(east))
        assertEquals(setOf(latin, TinySpeechPack.WEST.id, TinySpeechPack.JAPANESE.id, RecognitionRouting.requiredId("ca")), plan.speechIds().toSet())
        for (language in menu.languages) {
            val id = RecognitionRouting.resolveId(language, "automatic", compact, menu.languages, plan.ids.toSet() + east)
            assertTrue(id in plan.ids)
        }
        assertEquals(latin, RecognitionRouting.resolveId("en", "tinyasr", compact, listOf("en","fr"), setOf(latin)))
        assertEquals("whisper-large-v3-turbo-q8_0", RecognitionRouting.resolveId("auto","tinyasr",compact,menu.languages,emptySet()))
        val missing = setup.plan(catalog.filter { it.id != east }, translationId = compact)
        assertEquals(setOf("ru","en","uk"), missing.missingRecognition.toSet())
        assertTrue(missing.speechIds().isEmpty())
    }

    /** Opt in when checking that a new public revision works with Android's real downloader. */
    @Test fun downloadSharedPackOnceAndCheckDigest() {
        org.junit.Assume.assumeTrue(System.getenv("KAT_FETCH_TINYASR") == "1")
        val scratch = java.nio.file.Files.createTempDirectory("kat-tinyasr-").toFile()
        try {
            val part = catalog.single { it.id == east }.parts.single()
            val out = File(scratch, part.path)
            var last = 0L
            val downloader = ResumableDownload()
            downloader.download(part, out, {}) { last = it }
            assertEquals(33_400_935L, last)
            PackageIntegrity.verify(out, part.byteCount, part.sha256)
            downloader.download(part, out, {}) { fail("Already downloaded") }
        } finally {
            scratch.deleteRecursively()
        }
    }
}
