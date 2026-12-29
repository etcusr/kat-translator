package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.android.packages.PackageCatalog
import java.io.File

class MissingPackageTest {
    @Test fun retiredSelectionReturnsToAutoAndKeepsSupportedManualChoices() {
        for (old in listOf("index2b", "index-translate-2b-q4km", "tiny", "opus", "opus-tc-big-directions", null, "")) {
            assertEquals(AUTO_TRANSLATION, supportedTranslation(old))
        }
        for (current in listOf("auto", "index", "vox")) {
            assertEquals(current, supportedTranslation(current))
        }
    }
    @Test fun absentPackageCarriesItsIdForTheDownloadNotice() {
        val error=assertThrows(MissingPackageException::class.java) { requirePackagePath("ppocr-v5-mobile-det",null) { "Install the OCR text detector in Models." } }
        assertEquals(listOf("ppocr-v5-mobile-det"),error.ids)
        assertEquals("Install the OCR text detector in Models.",error.message)
        val path=File("installed")
        assertSame(path,requirePackagePath("any",path) { "unused" })
    }
    @Test fun translationHintOnlyOffersCurrentModels() {
        assertEquals(PackageCatalog.INDEX_ID, translationPackageFor("index"))
        assertEquals(PackageCatalog.VOX_ID, translationPackageFor("vox"))
        for (old in listOf("index2b", "opus", "tiny", "unknown")) assertNull(translationPackageFor(old))
    }
    @Test fun onlineSelectionDoesNotRequireLocalWeights() {
        val online = TranslationLanguages.choices(true)
        assertEquals(151, online.size)
        assertEquals(online.size, TranslationLanguages.byId.size)
        assertEquals(setOf("ban"), (online - TranslationLanguages.choices(false).toSet()).map { it.id }.toSet())
    }
    @Test fun translationChoiceDependsOnThePairAndAvailability() {
        val offline = TranslationLanguages.choices(false)
        assertEquals(150, offline.size)
        val languages = PackageCatalog.voxLanguages
        for (from in offline) for (to in offline) if (from != to) {
            val covered = from.id in languages && to.id in languages
            val expected = if (covered) "vox" else "index"
            assertEquals(expected, TranslationLanguages.resolveOffline(from.id, to.id, AUTO_TRANSLATION) { true })
            assertEquals("index", TranslationLanguages.resolveOffline(from.id, to.id, "index") { true })
            assertEquals("index", TranslationLanguages.resolveOffline(from.id, to.id, AUTO_TRANSLATION) { it == "index" })
            assertEquals(if (covered) "vox" else null,
                TranslationLanguages.resolveOffline(from.id, to.id, AUTO_TRANSLATION) { it == "vox" })
        }
        assertNull(TranslationLanguages.resolveOffline("ru", "en", AUTO_TRANSLATION) { false })
        assertNull(TranslationLanguages.resolveOffline("ru", "ban", AUTO_TRANSLATION) { true })
    }
    @Test fun autoDetectionCanStartWithVoxButRoutesTheActualPairAgain() {
        val onlyVox: (String) -> Boolean = { it == "vox" }
        assertTrue(TranslationLanguages.canPrepareVox("auto", "en"))
        assertFalse(TranslationLanguages.canPrepareVox("fi", "en"))
        assertFalse(TranslationLanguages.canPrepareVox("auto", "fi"))
        assertEquals("vox", TranslationLanguages.initialModel("auto", "en", AUTO_TRANSLATION, onlyVox))
        assertEquals("vox", TranslationLanguages.initialModel("auto", "en", AUTO_TRANSLATION) { true })
        assertNull(TranslationLanguages.initialModel("auto", "fi", AUTO_TRANSLATION, onlyVox))
        assertNull(TranslationLanguages.initialModel("fi", "en", AUTO_TRANSLATION, onlyVox))
        assertNull(TranslationLanguages.resolveOffline("auto", "en", AUTO_TRANSLATION, onlyVox))
        assertEquals("index", TranslationLanguages.resolveOffline("fi", "en", AUTO_TRANSLATION) { true })
        assertEquals("index", TranslationLanguages.initialModel("auto", "en", "index") { true })
        assertNull(TranslationLanguages.initialModel("auto", "en", "index", onlyVox))
        assertNull(TranslationLanguages.resolveOffline("ru", "en", "index", onlyVox))
    }
    @Test fun noticeActionsAreLocalized() {
        assertEquals("Download",UiStrings.text("Скачать",language="en"))
        assertEquals("Descargando Index 9B · 40%",UiStrings.text("Скачиваю %@ · %@%",null,"es","Index 9B",40))
    }
}
