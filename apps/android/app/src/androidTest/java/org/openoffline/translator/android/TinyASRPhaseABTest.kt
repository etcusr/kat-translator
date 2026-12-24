package org.openoffline.translator.android
import android.os.Debug
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.inference.TinySpeechPack
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.CancellationException
import kotlin.concurrent.thread

@RunWith(AndroidJUnit4::class)
class TinyASRPhaseABTest {
  @Test fun matchedRecordedAudio() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("syntheticTinyAB")=="1")
    val context=InstrumentationRegistry.getInstrumentation().targetContext
    val root=File(context.filesDir,"tiny-ab-39021c5")
    val tiny=File(root,"model.tzf.gz")
    val detector={context.assets.open(TinySpeechPack.VAD).use{it.readBytes()}}
    val pack=TinySpeechPack.EAST
    fun words(s:String)=Regex("[\\p{L}\\p{M}\\p{N}]+").findAll(s.lowercase()).map{it.value}.toList()
    var originalMatches=0;var independentMatches=0;var negativeChecks=0
    fun samples(f:File):FloatArray {
      val raw=f.readBytes();require(raw.isNotEmpty() && raw.size%2==0)
      val pcm=ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
      return FloatArray(raw.size/2){pcm.get().toFloat()/32768f}
    }
    File(root,"results.jsonl").bufferedWriter().use { writer ->
      fun log(row:JSONObject){writer.write(row.toString());writer.newLine();writer.flush()}
      OfflineMedia().use { media ->
        val start=System.nanoTime();media.preloadTiny(pack,tiny.path,detector)
        log(JSONObject().put("prepare",(System.nanoTime()-start)/1e9).put("pssKiB",Debug.getPss()).put("runtime",media.recognitionRuntime))
        for(corpus in listOf("original","independent")){
          val dir=File(root,corpus)
          val lines=File(dir,"cases.tsv").readLines().filter{it.isNotBlank()}
          assertEquals(if(corpus=="original")35 else 51,lines.size)
          for(line in lines){
            val (name,language,gold,condition)=line.split('\t',limit=4)
            require(name.endsWith(".wav") && !name.contains('/'))
            val pcm=samples(File(dir,name.removeSuffix(".wav")+".pcm"))
            for(lang in if(language=="none")listOf("en","ru") else listOf(language)){
              val t=System.nanoTime()
              val result=runCatching{media.transcribeTiny(pack,tiny.path,detector,pcm,lang)}
              val row=JSONObject().put("corpus",corpus).put("file",name).put("language",lang).put("gold",gold).put("condition",condition).put("wall",(System.nanoTime()-t)/1e9).put("pssKiB",Debug.getPss())
              if(result.isSuccess) row.put("text",result.getOrThrow().text) else row.put("error",result.exceptionOrNull()?.message ?: "unknown")
              log(row)
              val actual=result.getOrNull()?.text.orEmpty()
              if (gold.isEmpty()) {
                if(result.isFailure)assertEquals("No speech detected",result.exceptionOrNull()?.message)
                assertTrue("Unexpected words on negative fixture $corpus/$name/$lang",words(actual).isEmpty())
                negativeChecks++
              } else if (words(actual)==words(gold)) {
                if(corpus=="original")originalMatches++ else independentMatches++
              }
            }
          }
        }
        assertEquals(24,originalMatches)
        assertTrue("Independent speech fixture quality regressed",independentMatches>=37)
        assertEquals(44,negativeChecks)
        val clip=samples(File(root,"original/01-en-standard.pcm"))
        val long=FloatArray(clip.size*100){clip[it%clip.size]}
        val t=System.nanoTime()
        val r=media.transcribeTiny(pack,tiny.path,detector,long,"en")
        assertEquals(List(100){listOf("please","speak","slowly")}.flatten(),words(r.text))
        log(JSONObject().put("longText",r.text).put("audioSec",long.size/16000.0).put("wall",(System.nanoTime()-t)/1e9).put("pssKiB",Debug.getPss()))
        val entered=CountDownLatch(1)
        var cancelled=false
        val worker=thread {
          try { media.transcribeTiny(pack,tiny.path,detector,long,"en"){entered.countDown();false} }
          catch(e:CancellationException){cancelled=true}
        }
        assertTrue(entered.await(2,TimeUnit.SECONDS))
        Thread.sleep(50)
        val before=System.nanoTime();media.cancel()
        worker.join(3000)
        val cancelSec=(System.nanoTime()-before)/1e9
        assertFalse("Cancel stuck",worker.isAlive);assertTrue("Cancel did not reach running operation",cancelled)
        val recovery=media.transcribeTiny(pack,tiny.path,detector,clip,"en")
        assertTrue(recovery.text.isNotBlank())
        assertEquals(1,media.recognitionLoads)
        assertTrue(runCatching{media.transcribeTiny(pack,tiny.path,detector,clip,"vi")}.isFailure)
        val imported=AudioImport.decode(context,android.net.Uri.fromFile(File(root,"file.wav"))){false}
        assertTrue(imported.isNotEmpty())
        val importedText=media.transcribeTiny(pack,tiny.path,detector,imported,"en").text
        assertEquals(recovery.text,importedText)
        log(JSONObject().put("importText",importedText).put("samples",imported.size))
        log(JSONObject().put("cancelSec",cancelSec).put("cancelRecovered",recovery.text).put("unsupportedRejected",true))
      }
    }
    println("ANDROID_TINY_AB_PASS")
  }
}
