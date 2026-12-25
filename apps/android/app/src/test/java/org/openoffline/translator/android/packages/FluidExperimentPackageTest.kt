package org.openoffline.translator.android.packages

import org.openoffline.translator.inference.FluidSpeechExperiment
import org.junit.Assert.*
import org.junit.Test
import org.junit.Assume.assumeTrue
import java.io.File
import java.nio.file.Files

class FluidExperimentPackageTest {
    @Test fun descriptorIsPinnedOptionalAndExactCoverage() {
        val p=FluidExperimentPackage.descriptor
        assertEquals(25,p.languages.size)
        assertTrue(p.supports("ru"));assertTrue(p.supports("en"));assertFalse(p.supports("auto"));assertFalse(p.supports("vi"))
        assertEquals(PackageKind.ARCHIVE,p.kind)
        assertEquals("https://github.com/etcusr/kat-translator/releases/download/models-fluid-speech-pro-accuracy4-v1/fluid-experiment.tar.bz2",p.parts.single().remoteURL)
        assertEquals(726424587L,p.parts.single().byteCount)
        assertEquals("a1dab28f73422ceea211f5167a2d53d21761a042aea2e72f2e8e457657c3fb83",p.parts.single().sha256)
        assertEquals(9,p.files.size);assertEquals(p.id,p.archiveRoot)
        assertNull(RecognitionRouting.recommended(listOf(p),"auto",p.id))
        assertEquals(p.id,RecognitionRouting.resolveId("ru",p.id,"index",listOf("ru"),emptySet()))
        assertNotEquals(p.id,RecognitionRouting.resolveId("ru","automatic","index",listOf("ru"),emptySet()))
    }
    @Test fun fluidAutoAdmitsOnlyVerifiedRuUkSingleDirectionAndWhisperOrMissingBaseline() {
        fun route(lang:String="ru",request:String="automatic",single:Boolean=true,capable:Boolean=true,verified:Boolean=true,
                  base:String?=RecognitionRouting.requiredId("auto"),installed:Boolean=true) =
            RecognitionRouting.fluidAutoCandidate(request,lang,single,capable,verified,base,installed)
        assertTrue(route());assertTrue(route(lang="uk"));assertTrue(route(base="gigaam-v3-int8",installed=false))
        assertTrue(route(base=null,installed=false))
        assertFalse(route(base="gigaam-v3-int8"));assertFalse(route(base="parakeet-v2-en-int8"));assertTrue(route(base="asr-tinyasr-en-ru-uk-v8"));assertFalse(route(lang="en",base="asr-tinyasr-en-ru-uk-v8"))
        for(lang in FluidSpeechExperiment.languages-setOf("ru","uk"))assertFalse(lang,route(lang=lang))
        assertFalse(route(lang="auto"));assertFalse(route(lang="vi"));assertFalse(route(single=false));assertFalse(route(capable=false));assertFalse(route(verified=false))
        for(request in listOf("whisper","classic","tinyasr","system",FluidExperimentPackage.ID))assertFalse(request,route(request=request))
        assertEquals(RecognitionRouting.requiredId("auto"),RecognitionRouting.fluidLongFallback(RecognitionRouting.whisperIds.toSet()))
        assertEquals("whisper-large-v3-turbo-f16",RecognitionRouting.fluidLongFallback(setOf("whisper-large-v3-turbo-f16")))
        assertNull(RecognitionRouting.fluidLongFallback(setOf(FluidExperimentPackage.ID,"gigaam-v3-int8")))
        val tiny="asr-tinyasr-en-ru-uk-v8"
        assertEquals(tiny,RecognitionRouting.fluidLongFallback(setOf(tiny),tiny))
        assertEquals(tiny,RecognitionRouting.fluidReviewFallback(setOf(tiny,RecognitionRouting.requiredId("auto")),tiny))
        assertNull(RecognitionRouting.fluidReviewFallback(setOf(FluidExperimentPackage.ID),FluidExperimentPackage.ID))
    }
    @Test fun priorVersionPreferencesNeverGetSilentlyRewritten() {
        val id=FluidExperimentPackage.ID
        assertEquals(id,RecognitionRouting.restoredChoice("automatic",id,true))
        assertEquals("whisper",RecognitionRouting.restoredChoice("whisper",null,true))
        assertEquals("classic",RecognitionRouting.restoredChoice("automatic",null,true))
        assertEquals("automatic",RecognitionRouting.restoredChoice("automatic",null,false))
        assertEquals("gigaam-v3-int8",RecognitionRouting.restoredChoice("automatic","gigaam-v3-int8",true))
        assertEquals("tinyasr",RecognitionRouting.restoredChoice("tinyasr",null,false))
    }
    @Test fun selectedLanguageAndDurationAreExplicit() {
        FluidSpeechExperiment.languages.forEach { FluidSpeechExperiment.requireRequest(it,480000) }
        for(lang in listOf("auto","zh","vi",""))assertThrows(IllegalArgumentException::class.java) {
            FluidSpeechExperiment.requireRequest(lang,10000)
        }
        assertThrows(IllegalArgumentException::class.java) { FluidSpeechExperiment.requireRequest("ru",480001) }
    }
    @Test fun unknownTokenRequiresReviewWithoutChangingSource() {
        val raw="All nouns alongside the word<unk>say<unk> for<unk>y<unk> always begin with a capital letter."
        assertTrue(FluidSpeechExperiment.hasUnknownToken(raw));assertTrue(FluidSpeechExperiment.hasUnknownToken("<unk>"))
        assertFalse(FluidSpeechExperiment.hasUnknownToken("Do not cancel the entire order. The train leaves at 5.45."))
        assertFalse(FluidSpeechExperiment.hasUnknownToken("Здравствуйте! Так звучит мой голос."))
        assertFalse(FluidSpeechExperiment.hasUnknownToken("unknown words"))
        assertEquals(4,Regex("<unk>").findAll(raw).count())
        assertTrue(FluidSpeechExperiment.requiresReview("ru","Yeah."))
        assertTrue(FluidSpeechExperiment.requiresReview("ru","Možno gatka?"))
        assertFalse(FluidSpeechExperiment.requiresReview("ru","Нет."))
        assertFalse(FluidSpeechExperiment.requiresReview("ru","Станция New York"))
        assertFalse(FluidSpeechExperiment.requiresReview("uk","25"))
        assertFalse(FluidSpeechExperiment.requiresReview("en","Yeah."))
    }
    /** Optional local archive acceptance; ordinary tests do not need 800 MB of model material. */
    @Test fun verifiedLocalArchiveUsesExactExistingImporter() {
        val path=System.getProperty("katFluidArchive")
        assumeTrue(!path.isNullOrBlank())
        val archive=File(requireNotNull(path));val p=FluidExperimentPackage.descriptor
        val part=p.parts.single()
        PackageIntegrity.verify(archive,part.byteCount,part.sha256)
        val root=Files.createTempDirectory("fluid-import-acceptance").toFile()
        try {
            val out=File(root,"extracted")
            PackageIntegrity.extract(archive,out,p)
            PackageIntegrity.verifyDirectory(out,p.files)
            assertEquals(p.files.map { it.path }.toSet(),out.list()!!.toSet())
        } finally { root.deleteRecursively() }
    }
}
