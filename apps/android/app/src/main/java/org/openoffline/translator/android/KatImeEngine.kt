package org.openoffline.translator.android

import android.app.ActivityManager
import android.app.Application
import android.os.SystemClock
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.inference.*
import java.io.Closeable
import java.util.concurrent.CancellationException

/**
 * One IME worker owns this instance. Only cancel() crosses threads. Keep preview weights
 * between updates, never the audio, text or a reference to an Activity or editor.
 */
internal class KatImeEngine(private val app: Application) : Closeable {
    private val prefs = app.getSharedPreferences("kat", 0)
    private val packages = PackageDownloads.repository(app)
    private val calibration = RecognitionCalibration(app, packages)
    private val media = OfflineMedia()
    // One instance per action. Cancellation remains effective between
    // recognizing a segment and opening its translation model.
    @Volatile private var aborted = false
    private var closed = false
    private var recognitionId: String? = null
    private var recognitionLease: Closeable? = null
    @Volatile private var system: SystemSpeechRecognizer? = null
    private val translation = TranslationResources<IndexEngine, VoxEngine>()
    private var trimmed = false
    internal val compactPairLoaded get() = translation.vox != null && media.recognitionRuntime == "tinyasr"
    internal val recognitionLoads get() = media.recognitionLoads
    internal val modelsReleased get() = translation.vox == null && translation.voxLease == null &&
        media.recognitionRuntime == null && recognitionLease == null
    internal var voxLoads = 0
        private set
    @Volatile private var index: IndexEngine? = null

    // One action keeps the same language through every partial and the final pass.
    private val languages = KatImeLanguages.pair(prefs)
    private val spoken = KatImeLanguages.voice(prefs)
    private val preference = prefs.getString("recognitionPreference", "automatic")!!
    private val voiceTarget = languages.other(spoken) ?: languages.second

    var sourceCode = spoken
        private set
    var targetCode = voiceTarget
        private set
    var checkAmounts = false
        private set
    var reviewRequired = false
        private set

    private fun memory() = ActivityManager.MemoryInfo().also {
        app.getSystemService(ActivityManager::class.java).getMemoryInfo(it)
    }

    private val translationModel = supportedTranslation(prefs.getString("translationModel", null))

    private fun plan(choice: String, repair: Boolean): LocalRecognitionPlan {
        val route = translationPlanIdFor(translationModel, prefs.getString("deviceClass", null) == "strong")
        return LocalRecognitionPlan(packages, readLanguageSetup(prefs), voiceTarget, memory().totalMem,
            prefs.getFloat("deviceProjectionGflops", -1f), prefs.getBoolean("memorySaving", false),
            route, choice, repair, calibration)
    }

    private fun cancelled() = aborted || closed || Thread.currentThread().isInterrupted

    private fun guard() {
        if (cancelled()) throw CancellationException()
    }

    /** Verification is asynchronous on a cold process. Do not start a package transfer. */
    private fun awaitPackages() {
        val deadline = SystemClock.elapsedRealtime() + 15_000
        while (!packages.restored.value) {
            guard()
            check(SystemClock.elapsedRealtime() < deadline) { "Package check timed out" }
            Thread.sleep(25)
        }
        guard()
    }

    private fun canKeepCompactPair(): Boolean {
        if (trimmed || cancelled() || prefs.getBoolean("memorySaving", false)) return false
        val info = memory()
        return MediaCachePolicy.retain(info.totalMem, info.availMem, info.threshold, info.lowMemory)
    }

    /** Serialized with inference. A pressure notification disables reuse for this action. */
    fun trimMemory() {
        if (closed) return
        trimmed = true
        releasePair()
    }

    private fun releasePair() {
        try { translation.close() } finally { releaseRecognition() }
    }

    private fun releaseRecognition() {
        try {
            media.releaseRecognition()
        } finally {
            recognitionLease?.close()
            recognitionLease = null
            recognitionId = null
        }
    }

    fun transcribe(samples: FloatArray, partial: Boolean): String {
        guard()
        var keepTiny = false
        try {
            if (samples.isEmpty() || samples.all { it == 0f }) return ""
            if (preference == "system") {
                if (partial) return ""
                releaseRecognition()
                return SystemSpeechRecognizer(app, SystemSpeechRecognizer.InputMode.PACED_PIPE).use { local ->
                    system = local
                    try {
                        local.transcribe(samples, spoken, ::cancelled).text.trim().also { guard() }
                    } finally { system = null }
                }
            }
            awaitPackages()
            val choice = RecognitionRouting.restoredChoice(preference, prefs.getString("recognitionModel", null),
                legacy = prefs.getBoolean("setup.completed", false) && !prefs.contains("setup.asrPolicy") &&
                    packages.installedPath(RecognitionRouting.requiredId("auto")) == null)
            val repair = prefs.getBoolean("whisperDateTimeRepair", false)
            val plan = plan(choice, repair)
            val selected = checkNotNull(plan.recognitionPackageId(spoken, "voice"))
            val automaticFluid = choice == "automatic" && selected == FluidExperimentPackage.ID
            val id = if (automaticFluid && samples.size > FluidSpeechExperiment.maxFrames)
                checkNotNull(plan.fluidFallback(spoken, longRecording = true)) else selected

            fun decode(modelId: String): String {
                guard()
                val pack = checkNotNull(RecognitionRouting.recommended(packages.catalog, spoken, modelId))
                if (translation.vox != null && (pack.backend != "tinyasr" || !canKeepCompactPair()))
                    translation.close()
                if (recognitionId != modelId) {
                    releaseRecognition()
                    recognitionLease = packages.acquire(modelId)
                    recognitionId = modelId
                }
                if (pack.backend == FluidExperimentPackage.BACKEND) {
                    val info = memory()
                    check(samples.size <= FluidSpeechExperiment.maxFrames && info.totalMem >= 3_000_000_000L &&
                        !info.lowMemory && (media.recognitionRuntime == FluidSpeechExperiment.runtime ||
                            info.availMem >= 1_500_000_000L))
                }
                val path = checkNotNull(packages.installedPath(modelId))
                val transcript = media.recognizeInstalled(app, pack, path, samples, spoken, repair && !partial, ::cancelled)
                guard()
                return transcript.text.trim()
            }

            val text = decode(id)
            val uncertain = !partial && id == FluidExperimentPackage.ID && FluidSpeechExperiment.requiresReview(spoken, text)
            if (uncertain && automaticFluid) {
                val alternate = plan.fluidFallback(spoken, longRecording = false)
                if (alternate != null) {
                    try {
                        val retry = decode(alternate)
                        if (retry.isNotBlank() && !FluidSpeechExperiment.requiresReview(spoken, retry))
                            return RecordingPreview.sentence(retry)
                    } catch (e: CancellationException) { throw e }
                    catch (_: Exception) { guard() }
                }
            }
            // Match the main Voice workspace. A successful alternate already returned.
            // Keep the original visible even when the automatic retry was inconclusive.
            if (uncertain) reviewRequired = true
            // Only TinyASR may stay beside Vox, never Whisper, Fluid or a large model.
            keepTiny = !partial && text.isNotBlank() && !reviewRequired && media.recognitionRuntime == "tinyasr" && canKeepCompactPair()
            return if (partial) text else RecordingPreview.sentence(text)
        } catch (failure: Exception) {
            // An empty draft can still reuse a healthy recognizer. An interrupted or
            // broken load must not keep the model lease until the next dictation cut.
            if (partial && failure !is NoSpeechDetected) releasePair()
            throw failure
        } finally {
            if (!partial && !keepTiny) releasePair()
        }
    }

    fun translate(text: String, fromVoice: Boolean = false): String {
        guard()
        check(!fromVoice || !reviewRequired)
        require(text.isNotBlank() && '\u0000' !in text)
        val (from, to) = if (fromVoice) spoken to voiceTarget
            else imeDirection(languages, text, false, layout = KatLayouts.current(prefs).code)
        sourceCode = from
        targetCode = to
        awaitPackages()
        val model = TranslationLanguages.resolveOffline(from, to, translationModel) { candidate ->
            translationPackageFor(candidate)?.let(packages::installedPath) != null
        }
        val retain = fromVoice && model == "vox" && media.recognitionRuntime == "tinyasr" && canKeepCompactPair()
        if (!retain) releasePair()
        val id = checkNotNull(translationPackageFor(checkNotNull(model)))
        if (model == "vox") {
            try {
                return translation.withVox(retain, { packages.acquire(id) },
                    { VoxEngine(checkNotNull(packages.installedPath(id)).path).also { voxLoads++ } }, ::guard) { runtime ->
                    val checked = translateImeVox(text, from, to, fromVoice, ::guard) { part, whole ->
                        val clock = VoxSpokenClock.prepare(part, from, to, allowUnpunctuatedEnd = whole)
                        val prepared = VoxDecimalInput.prepare(clock, from, to, completeInput = whole)
                        guard()
                        runtime.translate(prepared, from, to)?.let { answer ->
                            val street = VoxVietnameseStreet.restore(answer.text, part, from, to, completeInput = whole)
                            val scale = VoxChineseScale.restore(street, part, from, to, completeInput = whole)
                            VoxExactCount.restore(scale, part, from, to, completeInput = whole)
                        }
                    }
                    // One warning covers the assembled dictation, even if a later phrase is correct.
                    if (checked.checkAmounts) checkAmounts = true
                    checked.text
                }
            } finally {
                // A cold open can itself consume the free-memory margin.
                if (retain && (translation.vox == null || !canKeepCompactPair())) releasePair()
            }
        }
        check(model == "index")
        return packages.acquire(id).use {
            val path = checkNotNull(packages.installedPath(id)).path
            guard()
            IndexEngine.open(path, mtp = prefs.getBoolean("mtpEnabled", true)).use { runtime ->
                index = runtime
                val preflight = runtime.preflight()
                try {
                    translateImeDraft(text, from, to, ::guard) { part, whole ->
                        val quality = whole && prefs.getBoolean("indexConditionalQuality", true)
                        val request = IndexRequest.qualityCandidate(part, from, to, quality)?.takeIf {
                            preflight.fits(it)
                        } ?: IndexRequest(part, to)
                        guard()
                        when (val answer = preflight.translate(request)) {
                            is TranslationResult.Success -> answer.text
                            TranslationResult.Cancelled -> throw CancellationException()
                            TranslationResult.Limit -> null
                            is TranslationResult.Failure -> error("Translation failed")
                        }
                    }
                } finally { index = null }
            }
        }.also { guard() }
    }

    fun cancel() {
        aborted = true
        media.cancel()
        system?.cancel()
        translation.vox?.cancel()
        index?.cancel()
    }

    override fun close() {
        if (closed) return
        closed = true
        try { translation.close() } finally {
            try { media.close() } finally { recognitionLease?.close(); recognitionLease = null }
        }
    }
}
