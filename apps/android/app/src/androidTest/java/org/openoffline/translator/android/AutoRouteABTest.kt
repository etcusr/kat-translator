package org.openoffline.translator.android

import android.net.Uri
import android.os.Debug
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.inference.TinySpeechPack
import org.openoffline.translator.android.packages.*
import java.io.File

@RunWith(AndroidJUnit4::class)
class AutoRouteABTest {
 @Test fun compare() {
    val args=InstrumentationRegistry.getArguments()
    assumeTrue(args.getString("autoRouteAB")=="1")
    val id=requireNotNull(args.getString("id"))
    val langs=requireNotNull(args.getString("langs")).split(",")
    val context=InstrumentationRegistry.getInstrumentation().targetContext
    require(context.packageName.endsWith(".acceptance"))
    val root=File(context.filesDir,"auto-route-review")
    val rows=JSONArray(File(root,"cases.json").readText())
    val repo=PackageDownloads.repository(context)
    val await=System.nanoTime()+180_000_000_000L
    while(!repo.restored.value && System.nanoTime()<await) Thread.sleep(100)
    assertTrue("Repository restore timeout",repo.restored.value)
    val pack=repo.catalog.single{it.id==id}
    require(pack.category==PackageCategory.RECOGNITION && pack.unavailableReason==null && langs.all(pack::supports))
    val path=requireNotNull(repo.installedPath(id)) { "No verified installed route: $id" }
    val detector={ context.assets.open(TinySpeechPack.VAD).use { it.readBytes() } }
    val vad=File(root,"vad.onnx").apply { if(!isFile)context.assets.open("silero_vad.onnx").use{src->outputStream().use{src.copyTo(it)}} }
    val tiny=if(pack.backend=="tinyasr")TinySpeechPack.fromId(id) else null
    val tinyPath=path.path
    val whisper=if(pack.backend=="whisper")if(path.isFile)path.path else File(path,"ggml-large-v3-turbo-q8_0.bin").path else ""
    val available=repo.catalog.filter{repo.installedPath(it.id)!=null}.map{it.id}.toSet()
    val rootCases=(0 until rows.length()).map{rows.getJSONObject(it)}
    File(root,"result-$id.jsonl").bufferedWriter().use { out->
      fun log(row:JSONObject){out.write(row.toString());out.newLine();out.flush()}
      for(language in langs) for(pref in listOf("automatic","tinyasr","whisper","classic",id)) {
        val route=RecognitionRouting.compatibleId(repo.catalog,language,pref,PackageLanguageSetup.AUTO_COMPACT,langs,available,pref=="automatic")
        log(JSONObject().put("type","route").put("language",language).put("request",pref).put("route",route).put("ready",route in available))
      }
      repo.acquire(id).use {
        OfflineMedia().use { media ->
            val start=System.nanoTime()
            when(pack.backend) {
                "tinyasr"->media.preloadTiny(requireNotNull(tiny),tinyPath,detector)
                "whisper"->media.preloadWhisper(whisper)
                "gigaam","parakeet"->media.preloadNemo(path.path,pack.backend=="parakeet")
                else->error("Unsupported backend")
            }
            log(JSONObject().put("type","ready").put("id",id).put("verified",true).put("restoreSeconds",repo.restorationSeconds)
              .put("loadSeconds",(System.nanoTime()-start)/1e9).put("runtime",media.recognitionRuntime).put("pssKiB",Debug.getPss()))
            fun one(row:JSONObject,lang:String,pass:Int) {
                val name=row.getString("file")
                require(name.matches(Regex("[a-zA-Z0-9._-]+\\.wav")))
                val d0=System.nanoTime()
                val samples=AudioImport.decode(context,Uri.fromFile(File(root,name))){false}
                val decode=(System.nanoTime()-d0)/1e9
                val s=System.nanoTime()
                val result=runCatching {
                    when(pack.backend) {
                      "tinyasr"->media.transcribeTiny(requireNotNull(tiny),tinyPath,detector,samples,lang)
                      "whisper"->media.transcribe(whisper,samples,lang)
                      "gigaam"->media.transcribeGigaAM(path.path,samples,vad.path).let { it.copy(text=RussianSpokenNumbers.normalize(it.text)) }
                      "parakeet"->media.transcribeParakeet(path.path,samples,vad.path,lang)
                      else->error("Unsupported backend")
                    }
                }
                val record=JSONObject().put("type","case").put("lang",lang).put("file",name)
                    .put("gold",row.getString("gold")).put("condition",row.getString("condition")).put("pass",pass)
                    .put("decodeSeconds",decode).put("seconds",(System.nanoTime()-s)/1e9).put("frames",samples.size)
                result.onSuccess{record.put("text",it.text)}.onFailure{record.put("error",it.message?:it.javaClass.simpleName)}
                log(record)
            }
            for(lang in langs) {
                val eligible=rootCases.filter{it.getString("language") in setOf(lang,"none")}
                require(eligible.isNotEmpty())
                one(eligible.first{it.getString("language")==lang},lang,-1)
                eligible.forEach{one(it,lang,0)}
            }
            assertEquals(1,media.recognitionLoads)
            log(JSONObject().put("type","end").put("loads",media.recognitionLoads).put("pssKiB",Debug.getPss()))
        }
      }
    }
 }
}
