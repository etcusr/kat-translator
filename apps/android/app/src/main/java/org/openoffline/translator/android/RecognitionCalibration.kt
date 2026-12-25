package org.openoffline.translator.android

import android.content.Context
import android.os.Build
import android.os.SystemClock
import org.json.JSONObject
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.inference.FluidSpeechExperiment
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.inference.TinySpeechPack
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale
import kotlin.math.max

/** Small on-device validation, not a population-wide quality claim. Only admitted real-language sets. */
internal object CalibrationPolicy {
    const val revision=1
    val languages=setOf("en","ru","uk")
    data class Score(val id:String,val errors:Int,val words:Int,val critical:Int,
                     val completed:Int,val expected:Int,val warmMillis:Long,val coldMillis:Long)
    fun tokens(text:String):List<String> = Regex("[\\p{L}\\p{N}]+")
        .findAll(Normalizer.normalize(text,Normalizer.Form.NFKC).lowercase(Locale.ROOT))
        .map { it.value }.toList()
    fun edits(a:List<String>,b:List<String>):Int {
        var row=IntArray(b.size+1){it}
        for(i in a.indices) {
            val next=IntArray(b.size+1);next[0]=i+1
            for(j in b.indices)next[j+1]=minOf(next[j]+1,row[j+1]+1,row[j]+if(a[i]==b[j])0 else 1)
            row=next
        }
        return row.last()
    }
    /** Critical meaning and completeness first; at most 2 additional word edits within the
     * known-reference sample are traded for latency. Cold startup matters for short use. */
    fun choose(scores:List<Score>,baseline:String?):String? {
        val safe=scores.filter { it.critical==0 && it.completed==it.expected && it.words>0 &&
            it.errors.toDouble()/it.words<=.20 && it.warmMillis<=6000 }
        if(safe.isEmpty())return null
        val best=safe.minOf { it.errors }
        return safe.filter { it.errors<=best+minOf(2,max(0,it.words/50)) }
            .minWithOrNull(compareBy<Score> { it.warmMillis + it.coldMillis/4 }.thenBy { it.errors }
                .thenBy { if(it.id==baseline)0 else 1 })?.id
    }
    fun digest(text:String):String=MessageDigest.getInstance("SHA-256")
        .digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
    fun signature(language:String, memory:Long, device:String, runtime:String, models:List<OfflinePackage>,
                  repair:Boolean):String=digest(listOf(revision,language,memory,device,runtime,repair,
        models.sortedBy { it.id }.joinToString("|"){ p->p.id+":"+p.parts.joinToString(","){it.sha256} }).joinToString("/"))
}

internal data class CalibrationFixture(val id:String,val language:String,val reference:String,
                                       val critical:List<String>,val frames:Int,val hash:String)
internal data class CalibrationResult(val key:String,val winner:String?,val scores:List<CalibrationPolicy.Score>)

/** All input audio is bundled public FLEURS; no user recording or network. A bounded, cooperative
 * worker acquires the same verified package owner as ordinary inference and closes every handle. */
internal class RecognitionCalibration(private val context:Context,private val packages:PackageRepository) {
    private val cache=context.getSharedPreferences("kat.asr.calibration",Context.MODE_PRIVATE)
    fun key(language:String,memory:Long,models:List<OfflinePackage>,repair:Boolean)=
        CalibrationPolicy.signature(language,memory,Build.FINGERPRINT,context.packageManager.getPackageInfo(context.packageName,0).longVersionCode.toString(),models,repair)
    fun cached(language:String,key:String):CalibrationResult? {
        return try {
            val json=JSONObject(cache.getString(language,null) ?: return null)
            if(json.getString("key")!=key)return null
            val a=json.getJSONArray("scores")
            val scores=(0 until a.length()).map { i ->
                val x=a.getJSONObject(i);CalibrationPolicy.Score(x.getString("id"),x.getInt("errors"),x.getInt("words"),
                    x.getInt("critical"),x.getInt("completed"),x.getInt("expected"),x.getLong("warm"),x.getLong("cold"))
            }
            CalibrationResult(key,json.optString("winner").takeIf { it.isNotBlank() },scores)
        } catch(_:Exception){null}
    }
    fun save(language:String,result:CalibrationResult) {
        val a=org.json.JSONArray()
        result.scores.forEach { s->a.put(JSONObject().put("id",s.id).put("errors",s.errors).put("words",s.words)
            .put("critical",s.critical).put("completed",s.completed).put("expected",s.expected)
            .put("warm",s.warmMillis).put("cold",s.coldMillis)) }
        cache.edit().putString(language,JSONObject().put("key",result.key).put("winner",result.winner.orEmpty())
            .put("scores",a).toString()).apply()
    }
    fun clear(){cache.edit().clear().apply()}
    private fun fixtures(language:String):List<CalibrationFixture> {
        val a=JSONObject(context.assets.open("asr-calibration/manifest.json").bufferedReader().use {it.readText()}).getJSONArray("fixtures")
        return (0 until a.length()).map { a.getJSONObject(it) }.filter { it.getString("language")==language }.map { x->
            val critical=x.getJSONArray("criticalTokens")
            CalibrationFixture(x.getString("id"),language,x.getString("gold"),(0 until critical.length()).map{critical.getString(it)},x.getInt("frames"),x.getString("pcmsha256"))
        }
    }
    private fun audio(f:CalibrationFixture):FloatArray {
        val b=context.assets.open("asr-calibration/"+f.id+".pcm").use {it.readBytes()}
        check(b.size==f.frames*2 && f.frames in 1..480000)
        check(MessageDigest.getInstance("SHA-256").digest(b).joinToString(""){"%02x".format(it)}==f.hash)
        val buffer=ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        return FloatArray(buffer.remaining()){buffer.get()/32768f}
    }
    fun run(language:String,key:String,models:List<OfflinePackage>,baseline:String?,repair:Boolean,
            abort:()->Boolean,progress:(Int,Int)->Unit,budget:Long=45_000L):CalibrationResult? {
        val clips=fixtures(language);if(clips.size<3 || models.size<2)return null
        val inputs=clips.map(::audio)
        val detector by lazy { context.assets.open(TinySpeechPack.VAD).use {it.readBytes()} }
        val vad=File(context.noBackupFilesDir,"silero_vad.onnx")
        if(!vad.isFile)context.assets.open("silero_vad.onnx").use { input->vad.outputStream().use{input.copyTo(it)} }
        val started=SystemClock.elapsedRealtime()
        data class Sample(val text:String,val ms:Long,val completed:Boolean)
        data class Raw(val id:String,val cold:Long,val samples:List<Sample>)
        val outcomes=mutableListOf<Raw>()
        for((index,pack) in models.withIndex()) {
            if(abort())return null
            if(SystemClock.elapsedRealtime()-started>=budget)return null
            progress(index+1,models.size)
            val path=packages.installedPath(pack.id) ?: return null
            var deadline=minOf(started+budget,SystemClock.elapsedRealtime()+8_000L)
            fun stopped()=abort() || SystemClock.elapsedRealtime()>=deadline
            val samples=mutableListOf<Sample>();var cold=0L
            try {
                packages.acquire(pack.id).use {
                    OfflineMedia().use { media ->
                        val t=SystemClock.elapsedRealtime()
                        val model=if(pack.backend=="whisper")if(path.isFile)path else path.walkTopDown().first{it.extension=="bin"} else path
                        when(pack.backend) {
                            FluidExperimentPackage.BACKEND->media.preloadFluidSpeechPro(model.path,language,::stopped)
                            "tinyasr"->media.preloadTiny(TinySpeechPack.fromId(pack.id),model.path,{detector},::stopped)
                            "gigaam","parakeet"->media.preloadNemo(model.path,pack.backend=="parakeet",::stopped)
                            "whisper"->media.preloadWhisper(model.path,::stopped)
                        }
                        cold=SystemClock.elapsedRealtime()-t
                        for(input in inputs) {
                            if(abort() || SystemClock.elapsedRealtime()-started>=budget)return null
                            deadline=minOf(started+budget,SystemClock.elapsedRealtime()+6_000L)
                            val tick=SystemClock.elapsedRealtime()
                            try {
                                val result=when(pack.backend) {
                                    FluidExperimentPackage.BACKEND->media.transcribeFluidSpeechPro(model.path,input,language,::stopped)
                                    "tinyasr"->media.transcribeTiny(TinySpeechPack.fromId(pack.id),model.path,{detector},input,language,::stopped)
                                    "gigaam"->media.transcribeGigaAM(model.path,input,vad.path,::stopped)
                                    "parakeet"->media.transcribeParakeet(model.path,input,vad.path,language,::stopped)
                                    "whisper"->media.transcribe(model.path,input,pack.runtimeLanguage(language),repair,false,::stopped)
                                    else->error("Unsupported calibration backend")
                                }
                                samples+=Sample(result.text,SystemClock.elapsedRealtime()-tick,true)
                            } catch(_:Exception) {
                                if(abort())return null
                                samples+=Sample("",SystemClock.elapsedRealtime()-tick,false)
                                if(stopped())break
                            }
                        }
                    }
                }
            } catch(_:Exception) { if(abort())return null }
            if(abort() || SystemClock.elapsedRealtime()-started>=budget)return null
            outcomes+=Raw(pack.id,cold,samples)
        }
        if(abort() || outcomes.size!=models.size || SystemClock.elapsedRealtime()-started>=budget)return null
        val alternate=outcomes.firstOrNull{it.id==baseline}
        val scores=outcomes.map { run ->
            var errors=0;var words=0;var critical=0;var complete=0;val latencies=mutableListOf<Long>()
            clips.forEachIndexed { i,f ->
                val r=run.samples.getOrNull(i)
                var sample=r
                if(run.id==FluidExperimentPackage.ID && r?.completed==true && FluidSpeechExperiment.requiresReview(language,r.text)) {
                    val b=alternate?.samples?.getOrNull(i)
                    sample=if(b?.completed==true && !FluidSpeechExperiment.requiresReview(language,b.text))
                        Sample(b.text,r.ms+b.ms+(alternate?.cold ?: 0L),true) else Sample("",r.ms,false)
                }
                val g=CalibrationPolicy.tokens(f.reference);val t=CalibrationPolicy.tokens(sample?.text.orEmpty())
                words+=g.size;errors+=CalibrationPolicy.edits(g,t)
                if(sample?.completed==true && t.isNotEmpty()) { complete++;latencies+=sample.ms }
                if(f.critical.any{it !in t})critical++
            }
            CalibrationPolicy.Score(run.id,errors,words,critical,complete,clips.size,
                latencies.sorted().let { if(it.isEmpty())Long.MAX_VALUE/2 else it[it.size/2] },run.cold)
        }
        return CalibrationResult(key,CalibrationPolicy.choose(scores,baseline),scores)
    }
}
