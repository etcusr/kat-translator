package org.openoffline.translator.android

import android.content.Context
import android.os.Build
import android.os.SystemClock
import org.json.JSONObject
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.inference.FluidSpeechExperiment
import org.openoffline.translator.inference.NoSpeechDetected
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.inference.TinySpeechPack
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale

/** Small on-device validation, not a population-wide quality claim. Only admitted real-language sets. */
internal object CalibrationPolicy {
    const val revision=2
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
    /** Exact paired corpus qualification; a changed package digest has no inherited score.
     * Raw Fluid RU errors are deliberately used, not optimistic simulated fallback results. */
    fun broadQuality(language:String,models:List<OfflinePackage>):Map<String,Double> {
        val tiny="asr-tinyasr-en-ru-uk-v8"
        val fluid=FluidExperimentPackage.ID
        val giga="gigaam-v3-int8"
        val pins=mapOf(
            tiny to setOf("5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"),
            fluid to setOf("a1dab28f73422ceea211f5167a2d53d21761a042aea2e72f2e8e457657c3fb83"),
            giga to setOf(
                "0ec54e5f130a91c0f228d21795ede10b31c992a1f73e45dcd827e843a71a9b50",
                "5d1cfef155d8e07f213bd2f3229b5f6c5c29355c7fa5c1b9eb62cb1925725254",
                "fd1d02f45c2ad3d6b67cc149811ad794ab4b020ed49a0a9e2790a8619d1cddd8",
                "17cc514451bcceac9c280068c71502f8448f99e9fb1456b8d0761651fd0392f2",
                "f00de6715714c7a63d08639cdbfaa40224eefc407302614bd19f1a8b98c875aa"))
        val qualified=when(language) {
            "ru"->mapOf(tiny to 58.0/786,fluid to 54.0/786,giga to 61.0/786)
            "uk"->mapOf(tiny to 14.0/200,fluid to 9.0/200)
            else->emptyMap()
        }
        return qualified.filterKeys { id->
            val expected=pins.getValue(id)
            models.any { it.id==id && it.parts.size==expected.size && it.parts.map{p->p.sha256}.toSet()==expected }
        }
    }
    private fun errorRate(s:Score)=s.errors.toDouble()/s.words
    private fun first(s:Score)=s.warmMillis+s.coldMillis
    // Approximate four short utterances per model load, without ignoring first-response cost.
    private fun cost(s:Score)=s.warmMillis+s.coldMillis/4.0
    private fun meaningfulSlower(slow:Long,fast:Long,minDelta:Long)=
        slow>=2L*maxOf(1L,fast) && slow-fast>=minDelta
    private fun materialSlow(slow:Score,fast:Score)=
        meaningfulSlower(slow.warmMillis,fast.warmMillis,150) ||
            meaningfulSlower(first(slow),first(fast),500)
    private fun extremeSlow(slow:Score,fast:Score)=
        meaningfulSlower(slow.warmMillis,fast.warmMillis,1000) ||
            meaningfulSlower(first(slow),first(fast),3000)
    private fun chooseGroup(scores:List<Score>,baseline:String?,quality:(Score)->Double):Score {
        val order=compareBy<Score>{cost(it)}.thenBy{quality(it)}.thenBy{if(it.id==baseline)0 else 1}.thenBy{it.id}
        val qualityBest=scores.minWith(compareBy<Score>{quality(it)}.then(order))
        return scores.filter { candidate ->
            val gap=quality(candidate)-quality(qualityBest)
            // An equal quality result uses minimum actual latency. Inferior quality only
            // trades for material speed, and not by moving a large delay to another phase.
            gap<=1e-9 || (cost(candidate)<cost(qualityBest) &&
                !materialSlow(candidate,qualityBest) &&
                ((gap<=.020000001 && materialSlow(qualityBest,candidate)) ||
                    (gap<=.050000001 && extremeSlow(qualityBest,candidate))))
        }.minWith(order)
    }
    /** Semantic/completeness gates precede quality and latency. Paired broad values are a
     * conservative quality floor, not a weighted WER claim. Unmatched candidates retain
     * admission and local scoring, without inventing their unknown population WER. */
    fun qualified(s:Score)=s.critical==0 && s.expected>0 && s.completed==s.expected &&
        s.words>0 && s.errors>=0 && errorRate(s)<=.20 &&
        s.warmMillis in 0..6000 && s.coldMillis in 0..45000
    fun choose(scores:List<Score>,baseline:String?,broad:Map<String,Double> = emptyMap()):String? {
        val safe=scores.filter(::qualified)
        if(safe.isEmpty())return null
        val matched=safe.filter{it.id in broad}
        if(matched.size<2)return chooseGroup(safe,baseline,::errorRate).id
        val representative=chooseGroup(matched,baseline){maxOf(errorRate(it),broad.getValue(it.id))}
        return chooseGroup(safe.filter { it.id !in broad }+representative,baseline,::errorRate).id
    }
    /** Use the same fallback while grading Fluid and while dictating. Unknown
     * candidates must not become the last resort simply because they are installed. */
    fun fluidFallback(installed: Set<String>, baseline: String?, scores: List<Score>,
                      longRecording: Boolean, broad: Map<String,Double> = emptyMap()): String? {
        val allowed = installed - FluidExperimentPackage.ID - scores.filterNot(::qualified).map { it.id }.toSet()
        val preferred = if (longRecording) RecognitionRouting.fluidLongFallback(allowed, baseline)
            else RecognitionRouting.fluidReviewFallback(allowed, baseline)
        return preferred ?: choose(scores.filter { it.id in allowed }, baseline, broad)
    }

    /** Reuse the measurements from verified profiles, including those saved before the
     * GigaAM pin correction. Keep the previous winner as the tie-breaker. */
    fun ranked(language:String,models:List<OfflinePackage>,result:CalibrationResult):CalibrationResult =
        result.copy(winner=choose(result.scores,result.winner,broadQuality(language,models)))

    /** Offline decoders report silence with a typed exception. On a verified speech
     * fixture this is a measured miss. Native errors and cancellations must still abort. */
    fun measuredText(decode:()->String):String = try { decode() } catch (_:NoSpeechDetected) { "" }
    /** An interrupted/failed execution is not a quality measurement. A returned empty
     * transcript is still an observed outcome; it is rejected by the score's quality gate. */
    fun completedComparison(expectedModels:List<String>, observedRuns:List<Pair<String,Int>>, clipCount:Int):Boolean =
        clipCount>0 && expectedModels.size>=2 && expectedModels.distinct().size==expectedModels.size &&
            observedRuns.map { it.first }==expectedModels && observedRuns.all { it.second==clipCount }
    /** Builds 35–37 did not distinguish a failed trial from an observed empty output.
     * Preserve unambiguously complete legacy profiles; an explicit new marker allows
     * genuine empty/incorrect outputs to be retained as failed quality evidence. */
    fun reusableComparison(scores:List<Score>, executionAttested:Boolean):Boolean =
        scores.size>=2 && scores.map { it.id }.distinct().size==scores.size &&
            scores.first().expected>0 && scores.all { it.expected==scores.first().expected &&
                it.completed in 0..it.expected } &&
            (executionAttested || scores.all { it.completed==it.expected })
    fun digest(text:String):String=MessageDigest.getInstance("SHA-256")
        .digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
    // Only the EAST English decoder changed. Apply the same suffix to legacy keys so an
    // old profile cannot bypass invalidation, and retain every unrelated measurement.
    fun decoderContract(runtime:String,language:String,models:List<OfflinePackage>):String =
        if(language=="en" && models.any { it.id==TinySpeechPack.EAST.id })
            "$runtime-east-en-onset-v1" else runtime
    fun signature(language:String, memory:Long, device:String, runtime:String, models:List<OfflinePackage>,
                  repair:Boolean):String=digest(listOf(revision,language,memory,device,decoderContract(runtime,language,models),repair,
        models.sortedBy { it.id }.joinToString("|"){ p->p.id+":"+p.parts.joinToString(","){it.sha256} }).joinToString("/"))
}

internal data class CalibrationFixture(val id:String,val language:String,val reference:String,
                                       val critical:List<String>,val frames:Int,val hash:String)
internal data class CalibrationResult(val key:String,val winner:String?,val scores:List<CalibrationPolicy.Score>)

/** All input audio is bundled public FLEURS; no user recording or network. A bounded, cooperative
 * worker acquires the same verified package owner as ordinary inference and closes every handle. */
internal class RecognitionCalibration(private val context:Context,private val packages:PackageRepository) {
    private val cache=context.getSharedPreferences("kat.asr.calibration",Context.MODE_PRIVATE)
    // Advance only when engine, decoder settings, shipped fixture or policy changes.
    // UI-only release versions must not erase a valid measured profile.
    private val runtimeContract="android-whisper1.9.6-sherpa1.13.8-ort1.28.2-tiny10-fluid-a4-v1"
    fun key(language:String,memory:Long,models:List<OfflinePackage>,repair:Boolean)=
        CalibrationPolicy.signature(language,memory,Build.FINGERPRINT,runtimeContract,models,repair)
    private data class Lookup(val memory:Long,val models:List<OfflinePackage>,val repair:Boolean,
                              val stored:String,val result:CalibrationResult?)
    private val lookup=java.util.concurrent.ConcurrentHashMap<String,Lookup>()
    fun cachedCompatible(language:String,memory:Long,models:List<OfflinePackage>,repair:Boolean):CalibrationResult? {
        // The app and keyboard use separate instances. Check the persisted profile on
        // every call, but avoid rebuilding and hashing its signature on each UI refresh.
        val stored=cache.getString(language,null) ?: return null
        lookup[language]?.takeIf { it.memory==memory && it.repair==repair && it.stored==stored &&
            it.models==models }?.let{return it.result}
        val signature=key(language,memory,models,repair)
        val result=(decode(stored,signature) ?: listOf("36","35").firstNotNullOfOrNull { prior ->
            // Builds 35/36 shipped precisely this runtime and revision-2 policy.
            decode(stored,CalibrationPolicy.signature(language,memory,Build.FINGERPRINT,prior,models,repair))?.copy(key=signature)
        })?.takeIf { it.scores.map { score->score.id }.sorted()==models.map { model->model.id }.sorted() }
            ?.let { CalibrationPolicy.ranked(language,models,it) }
        lookup[language]=Lookup(memory,models.toList(),repair,stored,result)
        return result
    }
    fun cached(language:String,key:String):CalibrationResult? =
        cache.getString(language,null)?.let { decode(it,key) }
    private fun decode(stored:String,key:String):CalibrationResult? {
        return try {
            val json=JSONObject(stored)
            if(json.getString("key")!=key)return null
            val a=json.getJSONArray("scores")
            val scores=(0 until a.length()).map { i ->
                val x=a.getJSONObject(i);CalibrationPolicy.Score(x.getString("id"),x.getInt("errors"),x.getInt("words"),
                    x.getInt("critical"),x.getInt("completed"),x.getInt("expected"),x.getLong("warm"),x.getLong("cold"))
            }
            val schema=json.optInt("executionSchema",0)
            if(schema !in 0..1 || !CalibrationPolicy.reusableComparison(scores,schema==1))return null
            val winner=json.optString("winner").takeIf { it.isNotBlank() }
            if(winner!=null && scores.none{it.id==winner && CalibrationPolicy.qualified(it)})return null
            if(winner==null && scores.any(CalibrationPolicy::qualified))return null
            CalibrationResult(key,winner,scores)
        } catch(_:Exception){null}
    }
    fun save(language:String,result:CalibrationResult) {
        val a=org.json.JSONArray()
        result.scores.forEach { s->a.put(JSONObject().put("id",s.id).put("errors",s.errors).put("words",s.words)
            .put("critical",s.critical).put("completed",s.completed).put("expected",s.expected)
            .put("warm",s.warmMillis).put("cold",s.coldMillis)) }
        lookup.remove(language)
        cache.edit().putString(language,JSONObject().put("key",result.key).put("winner",result.winner.orEmpty())
            .put("executionSchema",1).put("scores",a).toString()).apply()
    }
    fun clear(){lookup.clear();cache.edit().clear().apply()}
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
        val vad = if (models.any { it.backend == "gigaam" || it.backend == "parakeet" }) speechDetector(context) else null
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
                        if(stopped())return null
                        cold=SystemClock.elapsedRealtime()-t
                        for(input in inputs) {
                            if(abort() || SystemClock.elapsedRealtime()-started>=budget)return null
                            deadline=minOf(started+budget,SystemClock.elapsedRealtime()+6_000L)
                            val tick=SystemClock.elapsedRealtime()
                            val text=CalibrationPolicy.measuredText {
                                when(pack.backend) {
                                    FluidExperimentPackage.BACKEND->media.transcribeFluidSpeechPro(model.path,input,language,::stopped)
                                    "tinyasr"->media.transcribeTiny(TinySpeechPack.fromId(pack.id),model.path,{detector},input,language,::stopped)
                                    "gigaam"->media.transcribeGigaAM(model.path,input,checkNotNull(vad).path,::stopped)
                                    "parakeet"->media.transcribeParakeet(model.path,input,checkNotNull(vad).path,language,::stopped)
                                    "whisper"->media.transcribe(model.path,input,pack.runtimeLanguage(language),repair,false,::stopped)
                                    else->error("Unsupported calibration backend")
                                }.text
                            }
                            if(stopped())return null
                            samples+=Sample(text,SystemClock.elapsedRealtime()-tick,true)
                        }
                    }
                }
            } catch(_:Exception) { return null }
            if(abort() || SystemClock.elapsedRealtime()-started>=budget)return null
            outcomes+=Raw(pack.id,cold,samples)
        }
        if(abort() || SystemClock.elapsedRealtime()-started>=budget ||
            !CalibrationPolicy.completedComparison(models.map { it.id },
                outcomes.map { it.id to it.samples.count { sample->sample.completed } },clips.size))return null
        fun score(run: Raw, alternate: Raw? = null): CalibrationPolicy.Score {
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
            return CalibrationPolicy.Score(run.id,errors,words,critical,complete,clips.size,
                latencies.sorted().let { if(it.isEmpty())Long.MAX_VALUE/2 else it[it.size/2] },run.cold)
        }
        val broad = CalibrationPolicy.broadQuality(language,models)
        val independent = outcomes.filterNot { it.id == FluidExperimentPackage.ID }.associate { it.id to score(it) }
        val fallback = CalibrationPolicy.fluidFallback(independent.keys, baseline, independent.values.toList(),
            longRecording = false, broad = broad)
        val alternate = outcomes.firstOrNull { it.id == fallback }
        val scores = outcomes.map { independent[it.id] ?: score(it, alternate) }
        return CalibrationResult(key,CalibrationPolicy.choose(scores,baseline,broad),scores)
    }
}
