package org.openoffline.translator.android

import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.inference.*
import java.io.File

/** Explicit opt-in on the isolated acceptance APK, using synthetic clips only. */
@RunWith(AndroidJUnit4::class)
class PairDeviceTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private fun report(line:String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\nKAT,$line\n") })
    private fun now()=SystemClock.elapsedRealtimeNanos()
    private fun ms(start:Long)=(now()-start)/1_000_000

    @Test fun offlineAlternating() {
        assumeTrue(context.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("dialogFixtures")=="1")
        val packages=PackageDownloads.repository(context)
        val begin=now()
        while(!packages.restored.value && ms(begin)<90000)Thread.sleep(100)
        fun model(id:String)=requireNotNull(packages.installedPath(id)) { id }
        val whisper=model(RecognitionRouting.requiredId("auto")).walk().first { it.extension=="bin" }
        val pair=DialogPair("ru","en")
        fun clip(name:String):FloatArray {
            val file=File(context.cacheDir,"dialog-$name.wav")
            val path=requireNotNull(context.getExternalFilesDir(null))
            val pipe=inst.uiAutomation.executeShellCommand("cat $path/kat-test/$name.wav")
            ParcelFileDescriptor.AutoCloseInputStream(pipe).use { src -> file.outputStream().use { src.copyTo(it) } }
            return try { AudioImport.decode(context,Uri.fromFile(file)) { false } } finally { file.delete() }
        }
        val voices=mapOf("en" to model("vits-piper-en_US-lessac-medium"),"ru" to model("vits-piper-ru_RU-denis-medium"))
        OfflineMedia().use { media ->
            val start=now()
            VoxEngine(model(PackageCatalog.VOX_ID).path).use { vox ->
                report("load,vox,${ms(start)}")
                val ready=now()
                media.preloadWhisper(whisper.path)
                report("load,whisper,${ms(ready)}")
                val originals=mutableMapOf<String,String>()
                val results=mutableMapOf<String,String>()
                val clips=listOf("date","address","money","negation","time")
                report("clip,route,source,match,asr_ms,mt_ms,pcm_ms,complete_ms,same")
                for((index,theme) in (listOf("date")+clips).withIndex()) {
                    for(auto in listOf(index%2==1,index%2==0)) {
                        for(language in listOf("ru","en")) {
                            val name="$language-$theme"
                            val audio=clip(name)
                            val voice=voices.getValue(pair.other(language)!!)
                            val weights=voice.walk().first { it.extension=="onnx" && "encoder" !in it.name }.path
                            val tokens=voice.walk().first { it.name=="tokens.txt" }.path
                            val data=voice.walk().first { it.name=="espeak-ng-data" }.path
                            media.preloadPiper(weights,tokens,data)
                            val time=now()
                            val transcript=media.transcribe(whisper.path,audio,if(auto)"auto" else language)
                            val asr=ms(time)
                            val target=pair.other(transcript.language)
                            if(target==null || target==language) {
                                report("$name,$auto,${transcript.language},0,$asr,,,,false")
                                continue
                            }
                            val translation=checkNotNull(vox.translate(transcript.text,transcript.language,target))
                            val mt=ms(time)-asr
                            var pcm=0L
                            val speech=media.synthesizePiper(weights,tokens,data,translation.text) { samples,rate ->
                                if (pcm==0L && rate>0 && samples.any { it!=0f })pcm=ms(time)
                            }
                            assertTrue(speech.samples.any { it!=0f })
                            val total=ms(time)
                            val same=originals.getOrPut(name){transcript.text}==transcript.text &&
                                results.getOrPut(name){translation.text}==translation.text
                            val label=if(index==0)"warm-$name" else name
                            report("$label,$auto,${transcript.language},1,$asr,$mt,${if(pcm>0)pcm else total},$total,$same")
                        }
                    }
                }
                val pack=TinySpeechPack.EAST
                for(language in listOf("ru","en")) {
                    val audio=clip("$language-date")
                    val time=now()
                    val transcript=media.transcribeTiny(pack,model(pack.id).path,
                        { context.assets.open(TinySpeechPack.VAD).use { it.readBytes() } },audio,language)
                    assertTrue(transcript.text.isNotBlank())
                    val translated=checkNotNull(vox.translate(transcript.text,language,pair.other(language)!!))
                    assertTrue(translated.text.isNotBlank())
                    report("tinyasr,$language,${ms(time)}")
                }
            }
        }
    }
}
