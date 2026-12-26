package org.openoffline.translator.android.packages

import org.junit.Assert.*
import org.junit.Test
import java.io.File

class RecognitionRoutingTest {
    @Test fun fixedVoiceRequestUsesActualSourceNotTextAuto() {
        // Voice resolves the stored Text Auto choice to the last explicit language.
        assertTrue(RecognitionRouting.isFixedVoiceRequest("voice","ru"))
        assertTrue(RecognitionRouting.isFixedVoiceRequest("voice","en"))
        assertFalse(RecognitionRouting.isFixedVoiceRequest("voice","auto"))
        assertFalse(RecognitionRouting.isFixedVoiceRequest("text","ru"))
        assertFalse(RecognitionRouting.isFixedVoiceRequest("camera","ru"))
    }
    @Test fun compactWhisperRetainsAllLanguagesAndAliasesWithoutReplacingAuto() {
        val all=catalog()
        val full=all.single { it.id=="whisper-large-v3-turbo-f16" }
        val compact=all.single { it.id=="whisper-large-v3-turbo-q8_0" }
        assertEquals("whisper",compact.backend)
        assertEquals(full.languages,compact.languages)
        for(language in full.languages)assertEquals(full.runtimeLanguage(language),compact.runtimeLanguage(language))
        assertTrue(compact.downloadBytes<full.downloadBytes)
        assertNull(compact.unavailableReason)
        assertEquals("gigaam-v3-int8",RecognitionRouting.recommended(all,"ru")!!.id)
    }
    private fun catalog():List<OfflinePackage> {
        var root=File(System.getProperty("user.dir")!!)
        while(!File(root,"assets/catalogs/models.json").exists())root=root.parentFile ?: error("No catalog")
        return PackageCatalog.load { File(root,"assets/catalogs/$it").readText() }
    }
    @Test fun russianHasPriorityEvenWhenParakeetAlsoSupportsIt() {
        val all=catalog()
        assertTrue(all.single { it.id=="parakeet-v3-int8" }.supports("ru"))
        assertEquals("gigaam-v3-int8",RecognitionRouting.recommended(all.reversed(),"ru")!!.id)
    }
    @Test fun parakeetV3IsVersionedWithoutChangingDefaultRoutingOrFreshList() {
        val all = catalog()
        val previous = all.single { it.id == PackageCatalog.PARAKEET_V3_PREVIOUS_ID }
        val current = all.single { it.id == PackageCatalog.PARAKEET_V3_ID }
        assertEquals("parakeet", current.backend)
        assertEquals(PackageKind.FILES, current.kind)
        assertEquals(previous.languages, current.languages)
        assertEquals(25, current.languages.size)
        assertEquals(670478772L, previous.downloadBytes)
        assertEquals(671607391L, current.downloadBytes)
        val oldRevision = "2bda32ec70b097a55adaa07d9a7173915b43cc78"
        val newRevision = "47ae16ffe8296c615b38407145d645adf5f9e8c0"
        assertTrue(previous.parts.all { "/resolve/$oldRevision/" in it.remoteURL })
        assertTrue(current.parts.all { "/resolve/$newRevision/" in it.remoteURL })
        assertEquals(listOf(
            "269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8",
            "0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5",
            "cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98",
            "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"
        ), current.parts.map { it.sha256 })
        assertEquals(previous.parts.last().sha256, current.parts.last().sha256)
        assertFalse(PackageCatalog.showRecognitionPackage(previous, PackageStatus(), null))
        assertTrue(PackageCatalog.showRecognitionPackage(current, PackageStatus(), null))
        assertTrue(PackageCatalog.showRecognitionPackage(previous, PackageStatus(), previous.id))
        for (locale in org.openoffline.translator.android.UiStrings.supportedLanguages) {
            assertEquals("Parakeet TDT v3",org.openoffline.translator.android.UiStrings.text(current.title,language=locale))
            assertEquals("Parakeet TDT v3 · 2025-08",org.openoffline.translator.android.UiStrings.text(previous.title,language=locale))
        }
        for (phase in PackagePhase.entries.filter { it != PackagePhase.ABSENT }) {
            assertTrue(PackageCatalog.showRecognitionPackage(previous, PackageStatus(phase), null))
        }
        assertEquals("parakeet-v2-en-int8",RecognitionRouting.requiredId("en"))
        assertEquals("gigaam-v3-int8",RecognitionRouting.requiredId("ru"))
        assertEquals("whisper-large-v3-turbo-q8_0",RecognitionRouting.requiredId("de"))
        for (pack in listOf(previous,current)) {
            assertEquals(pack.id,RecognitionRouting.resolveId("ru",pack.id,PackageCatalog.INDEX_ID,listOf("ru"),setOf(pack.id)))
        }
    }
    @Test fun englishAlwaysUsesV2RegardlessOfCatalogOrder() {
        val all=catalog()
        assertEquals(setOf("en"),all.single { it.id=="parakeet-v2-en-int8" }.languages)
        for(order in listOf(all,all.reversed()))assertEquals("parakeet-v2-en-int8",RecognitionRouting.recommended(order,"en")!!.id)
    }
    @Test fun everyOtherWhisperLanguageUsesQ8IncludingAuto() {
        val all=catalog()
        val whisper=all.single { it.id=="whisper-large-v3-turbo-q8_0" }
        for(language in (whisper.languages-setOf("ru","en"))+"auto") {
            assertEquals(language,whisper.id,RecognitionRouting.recommended(all.reversed(),language)!!.id)
        }
        assertNull(RecognitionRouting.recommended(all,"invalid"))
    }
    @Test fun missingOrUnavailableRequiredModelNeverSubstitutesAnotherEngine() {
        val all=catalog()
        for((language,id) in listOf("ru" to "gigaam-v3-int8","en" to "parakeet-v2-en-int8","de" to "whisper-large-v3-turbo-q8_0")) {
            val missing=all.filter { it.id!=id }
            assertNull(RecognitionRouting.recommended(missing,language))
            assertTrue(PackageLanguageSetup(language,listOf("en"),true,false).plan(missing,translationId=PackageCatalog.INDEX_ID).missingRecognition.contains(language))
            assertNull(RecognitionRouting.recommended(all.map { if(it.id==id)it.copy(unavailableReason="Unavailable") else it },language))
        }
    }
    @Test fun setupUsesTheSameThreeModelsWithoutDuplicates() {
        val setup=PackageLanguageSetup("ru",listOf("en","de","fr"),true,false).plan(catalog(),translationId=PackageCatalog.INDEX_ID)
        assertEquals(listOf("gigaam-v3-int8","parakeet-v2-en-int8","whisper-large-v3-turbo-q8_0"),setup.packages.filter { it.category==PackageCategory.RECOGNITION }.map { it.id })
    }
}
