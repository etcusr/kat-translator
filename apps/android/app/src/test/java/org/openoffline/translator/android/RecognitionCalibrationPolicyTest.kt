package org.openoffline.translator.android
import java.io.File
import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.android.packages.PackageCatalog
import org.openoffline.translator.inference.NoSpeechDetected
import org.openoffline.translator.inference.TinySpeechPack
class RecognitionCalibrationPolicyTest {
    private fun score(id:String,edits:Int,cost:Long,critical:Int=0,complete:Int=4)=
        CalibrationPolicy.Score(id,edits,100,critical,complete,4,cost,100)
    @Test fun fluidCanRecoverViaAQualifiedInstalledModelWhenTheBaselineFailed() {
        val tiny = TinySpeechPack.EAST.id
        val giga = "gigaam-v3-int8"
        val fluid = org.openoffline.translator.android.packages.FluidExperimentPackage.ID
        val whisper = "whisper-large-v3-turbo-q8_0"
        val scores = listOf(score(tiny, 0, 100, critical = 1), score(giga, 3, 300), score(fluid, 0, 200))
        for (long in listOf(false, true)) {
            val installed = setOf(tiny, giga, fluid, "unmeasured")
            assertEquals(giga, CalibrationPolicy.fluidFallback(installed, tiny, scores, long))
            assertNull(CalibrationPolicy.fluidFallback(installed - giga, tiny, scores, long))
            assertNull(CalibrationPolicy.fluidFallback(installed, tiny, scores.filterNot { it.id == giga }, long))
            assertEquals(if (long) whisper else giga,
                CalibrationPolicy.fluidFallback(installed + whisper, giga, scores, long))
            assertEquals(giga, CalibrationPolicy.fluidFallback(installed + whisper, tiny,
                scores + score(whisper, 2, 100, complete = 3), long))
        }
    }

    @Test fun pairedEnglishPixelScoresFavorParakeetWhileBothPassTheCriticalTokenCheck() {
        val tiny = CalibrationPolicy.Score(TinySpeechPack.EAST.id, 9, 89, 0, 4, 4, 162, 322)
        val parakeet = CalibrationPolicy.Score("parakeet-v2-en-int8", 4, 89, 0, 4, 4, 754, 1802)
        assertEquals(parakeet.id, CalibrationPolicy.choose(listOf(tiny, parakeet), tiny.id))
        assertEquals(tiny.id, CalibrationPolicy.choose(listOf(tiny, parakeet.copy(critical=1)), parakeet.id))
    }

    @Test fun noSpeechIsAMeasuredMissWhileInterruptedOrFailedTrialsAbort() {
        val miss=CalibrationPolicy.measuredText { throw NoSpeechDetected() }
        assertEquals("",miss)
        assertEquals("Нет.",CalibrationPolicy.measuredText { "Нет." })
        val words=CalibrationPolicy.tokens(miss)
        assertEquals(2,CalibrationPolicy.edits(listOf("не","разрешено"),words))
        val bad=score("missed",2,10,complete=3)
        assertEquals("complete",CalibrationPolicy.choose(listOf(bad,score("complete",3,300)),"missed"))
        assertThrows(CancellationException::class.java) {
            CalibrationPolicy.measuredText { throw CancellationException() }
        }
        assertThrows(IllegalStateException::class.java) {
            CalibrationPolicy.measuredText { error("Decoder failed") }
        }
    }

    @Test fun onlyEnglishEastNeedsFreshCalibrationAfterTheEndpointChange() {
        var root=File(System.getProperty("user.dir")!!)
        while(!File(root,"assets/catalogs/models.json").exists()) root=root.parentFile ?: error("No catalog")
        val catalog=PackageCatalog.load { File(root,"assets/catalogs/$it").readText() }
        val east=catalog.single { it.id==TinySpeechPack.EAST.id }
        val latin=catalog.single { it.id==TinySpeechPack.LATIN.id }
        for (version in listOf("35","36","current")) {
            for (lang in listOf("ru","uk")) assertEquals(version,CalibrationPolicy.decoderContract(version,lang,listOf(east)))
            assertEquals(version,CalibrationPolicy.decoderContract(version,"en",listOf(latin)))
            assertEquals("$version-east-en-onset-v1",CalibrationPolicy.decoderContract(version,"en",listOf(east)))
        }
    }

    @Test fun realGigaPackageAndSavedMeasurementsUseTheRussianQualityFloor() {
        var root=File(System.getProperty("user.dir")!!)
        while(!File(root,"assets/catalogs/models.json").exists()) root=root.parentFile ?: error("No catalog")
        val catalog=PackageCatalog.load { File(root,"assets/catalogs/$it").readText() }
        val giga=catalog.single { it.id=="gigaam-v3-int8" }
        val tiny=catalog.single { it.id==TinySpeechPack.EAST.id }
        val models=listOf(giga,tiny)
        assertEquals(mapOf(giga.id to 61.0/786,tiny.id to 58.0/786),CalibrationPolicy.broadQuality("ru",models))
        val scores=listOf(score(giga.id,0,290),score(tiny.id,0,300))
        val previous=CalibrationResult("existing",giga.id,scores)
        assertEquals(previous.copy(winner=tiny.id),CalibrationPolicy.ranked("ru",models,previous))
        for(i in giga.parts.indices) {
            val changed=giga.parts.toMutableList()
            changed[i]=changed[i].copy(sha256="0".repeat(64))
            val different=listOf(giga.copy(parts=changed),tiny)
            assertEquals(setOf(tiny.id),CalibrationPolicy.broadQuality("ru",different).keys)
            assertEquals(previous,CalibrationPolicy.ranked("ru",different,previous))
        }
    }
    @Test fun incompleteExecutionsCannotPublishANewComparison() {
        val expected=listOf("tiny","fluid")
        assertTrue(CalibrationPolicy.completedComparison(expected,listOf("tiny" to 4,"fluid" to 4),4))
        // Native error / timeout, missing or repeated run, and empty corpus are not a complete measurement.
        assertFalse(CalibrationPolicy.completedComparison(expected,listOf("tiny" to 4,"fluid" to 3),4))
        assertFalse(CalibrationPolicy.completedComparison(expected,listOf("tiny" to 4,"fluid" to 0),4))
        assertFalse(CalibrationPolicy.completedComparison(expected,listOf("tiny" to 4),4))
        assertFalse(CalibrationPolicy.completedComparison(expected,listOf("tiny" to 4,"tiny" to 4),4))
        assertFalse(CalibrationPolicy.completedComparison(expected,listOf("tiny" to 4,"fluid" to 4),0))
        // An actually completed trial can still fail every quality gate, which is an honest result.
        assertNull(CalibrationPolicy.choose(listOf(score("tiny",40,10),score("fluid",30,30)),null))
    }
    @Test fun legacyPartialComparisonsAreNotReusedButValidMigrationIsPreserved() {
        val exact=listOf(score("tiny",0,10),score("fluid",1,20))
        assertTrue(CalibrationPolicy.reusableComparison(exact,false))
        val partial=listOf(exact[0],exact[1].copy(completed=3))
        assertFalse(CalibrationPolicy.reusableComparison(partial,false))
        assertTrue(CalibrationPolicy.reusableComparison(partial,true)) // actually observed poor quality in the new schema
        assertFalse(CalibrationPolicy.reusableComparison(listOf(exact[0]),true))
        assertFalse(CalibrationPolicy.reusableComparison(listOf(exact[0],exact[0]),true))
        assertFalse(CalibrationPolicy.reusableComparison(listOf(exact[0],exact[1].copy(expected=5)),true))
    }
    @Test fun qualityGatesBeforeSpeed() {
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",10,10),score("better",1,500)), "fast"))
        assertEquals("fast",CalibrationPolicy.choose(listOf(score("fast",2,10),score("better",1,500)), "better"))
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",0,10,critical=1),score("better",2,500)), "fast"))
        assertNull(CalibrationPolicy.choose(listOf(score("partial",0,10,complete=1)),null))
    }
    @Test fun qualityFirstUnlessMeaningfulMultiplesSlower() {
        // Better quality wins against a moderately faster route, even for one word.
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",2,300),score("better",1,500)), "fast"))
        assertEquals("fast",CalibrationPolicy.choose(listOf(score("fast",1,300),score("better",1,500)), "better"))
        // A 2x ratio of a few milliseconds isn't a meaningful delay.
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",2,10),score("better",1,25)), "fast"))
        // Speed trade is restricted to comparable quality unless delay is in seconds.
        assertEquals("fast",CalibrationPolicy.choose(listOf(score("fast",2,100),score("better",1,400)), "better"))
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",5,100),score("better",1,400)), "fast"))
        assertEquals("fast",CalibrationPolicy.choose(listOf(score("fast",5,100),score("better",1,3000)), "better"))
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",12,100),score("better",1,3000)), "fast"))
    }
    @Test fun coldAndWarmAreMeaningfulAndQualityIsNormalized() {
        fun sample(id:String,errors:Int,words:Int,warm:Long,cold:Long)=
            CalibrationPolicy.Score(id,errors,words,0,4,4,warm,cold)
        assertEquals("better",CalibrationPolicy.choose(listOf(sample("faster",2,50,100,150),sample("better",3,100,160,180)),null))
        assertEquals("faster",CalibrationPolicy.choose(listOf(sample("faster",2,100,100,150),sample("better",1,100,160,2000)),null))
        // Do not trade quality for cold speed when warm latency becomes materially slower.
        assertEquals("better",CalibrationPolicy.choose(listOf(sample("faster",2,100,450,0),sample("better",1,100,100,2000)),null))
    }
    @Test fun broaderPairedQualityCannotBeOverwrittenByTinyCalibration() {
        val tiny="asr-tinyasr-en-ru-uk-v8"
        val fluid="fluid-speech-pro-accuracy4-experimental"
        val ru=mapOf(tiny to 58.0/786,fluid to 54.0/786)
        val uk=mapOf(tiny to 14.0/200,fluid to 9.0/200)
        fun sample(id:String,e:Int,w:Int,t:Long,c:Long)=CalibrationPolicy.Score(id,e,w,0,4,4,t,c)
        val ruScores=listOf(sample(tiny,0,56,115,335),sample(fluid,0,56,397,1825))
        val ukScores=listOf(sample(tiny,5,58,100,346),sample(fluid,0,58,308,1825))
        assertEquals(tiny,CalibrationPolicy.choose(ruScores,tiny,ru))
        assertEquals(fluid,CalibrationPolicy.choose(ukScores,tiny,uk))
        // Equal local transcripts with similar latency still use the independently qualified quality.
        assertEquals(fluid,CalibrationPolicy.choose(listOf(sample(tiny,0,56,300,335),sample(fluid,0,56,350,400)),tiny,ru))
        // Unrelated/local-only candidate cannot erase the paired cohort's ranking.
        assertEquals(fluid,CalibrationPolicy.choose(listOf(sample(tiny,0,56,300,335),sample(fluid,0,56,350,400),sample("other",8,56,20,20)),tiny,ru))
    }
    @Test fun broadQualificationOnlyAppliesToExactPinnedPackages() {
        val fluid=org.openoffline.translator.android.packages.FluidExperimentPackage.descriptor
        val tiny=fluid.copy(id="asr-tinyasr-en-ru-uk-v8",
            parts=listOf(fluid.parts.single().copy(sha256=org.openoffline.translator.inference.TinySpeechPack.EAST.sha256)))
        assertEquals(2,CalibrationPolicy.broadQuality("ru",listOf(fluid,tiny)).size)
        assertEquals(2,CalibrationPolicy.broadQuality("uk",listOf(fluid,tiny)).size)
        assertTrue(CalibrationPolicy.broadQuality("en",listOf(fluid,tiny)).isEmpty())
        val changed=fluid.copy(parts=listOf(fluid.parts.single().copy(sha256="0".repeat(64))))
        assertEquals(setOf(tiny.id),CalibrationPolicy.broadQuality("ru",listOf(changed,tiny)).keys)
    }
    @Test fun normalizedUnicodeWordsAndCriticalTokens() {
        assertEquals(listOf("нет","70","км"),CalibrationPolicy.tokens("Нет, 70 км!"))
        assertEquals(1,CalibrationPolicy.edits(listOf("не","разрешено"),listOf("разрешено")))
        assertEquals(0,CalibrationPolicy.edits(CalibrationPolicy.tokens("Не сегодня."),CalibrationPolicy.tokens("НЕ сегодня")))
    }
    @Test fun fingerprintVersionLanguageMemoryAndRepairInvalidate() {
        fun k(l:String="ru",m:Long=8_000_000_000,v:String="34",r:Boolean=false)=CalibrationPolicy.signature(l,m,"device",v,emptyList(),r)
        assertNotEquals(k(),k(l="uk"));assertNotEquals(k(),k(m=16_000_000_000));assertNotEquals(k(),k(v="35"));assertNotEquals(k(),k(r=true))
    }
}
