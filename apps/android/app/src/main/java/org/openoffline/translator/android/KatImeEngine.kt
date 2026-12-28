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
    @Volatile private var vox: VoxEngine? = null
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

    private fun memory() = ActivityManager.MemoryInfo().also {
        app.getSystemService(ActivityManager::class.java).getMemoryInfo(it)
    }

    private val translationModel = supportedTranslation(prefs.getString("translationModel", null))

    private fun plan(choice: String, repair: Boolean): LocalRecognitionPlan {
        val translation = translationPlanIdFor(translationModel, prefs.getString("deviceClass", null) == "strong")
        return LocalRecognitionPlan(packages, readLanguageSetup(prefs), voiceTarget, memory().totalMem,
            prefs.getFloat("deviceProjectionGflops", -1f), prefs.getBoolean("memorySaving", false),
            translation, choice, repair, calibration)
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
                checkNotNull(RecognitionRouting.fluidLongFallback(plan.verifiedFluidFallbacks(spoken),
                    plan.baselineRecognitionPackageId(spoken))) else selected

            fun decode(modelId: String): String {
                guard()
                val pack = checkNotNull(RecognitionRouting.recommended(packages.catalog, spoken, modelId))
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
            if (!partial && automaticFluid && id == selected && FluidSpeechExperiment.requiresReview(spoken, text)) {
                val alternate = RecognitionRouting.fluidReviewFallback(plan.verifiedFluidFallbacks(spoken),
                    plan.baselineRecognitionPackageId(spoken))
                if (alternate != null) {
                    try {
                        val retry = decode(alternate)
                        if (retry.isNotBlank() && !FluidSpeechExperiment.requiresReview(spoken, retry))
                            return RecordingPreview.sentence(retry)
                    } catch (e: CancellationException) { throw e }
                    catch (_: Exception) { guard() }
                }
            }
            return if (partial) text else RecordingPreview.sentence(text)
        } finally {
            if (!partial) releaseRecognition()
        }
    }

    fun translate(text: String, fromVoice: Boolean = false): String {
        guard()
        require(text.isNotBlank() && '\u0000' !in text)
        releaseRecognition()
        val (from, to) = if (fromVoice) spoken to voiceTarget
            else imeDirection(languages, text, false, layout = KatLayouts.current(prefs).code)
        sourceCode = from
        targetCode = to
        awaitPackages()
        val model = checkNotNull(TranslationLanguages.resolveOffline(from, to, translationModel) { candidate ->
            translationPackageFor(candidate)?.let(packages::installedPath) != null
        })
        val id = checkNotNull(translationPackageFor(model))
        return packages.acquire(id).use {
            val path = checkNotNull(packages.installedPath(id)).path
            guard()
            if (model == "vox") {
                VoxEngine(path).use { runtime ->
                    vox = runtime
                    try {
                        translatePieces(text) { part, whole ->
                            val clock = VoxSpokenClock.prepare(part, from, to, allowUnpunctuatedEnd = whole)
                            val prepared = VoxDecimalInput.prepare(clock, from, to, completeInput = whole)
                            guard()
                            runtime.translate(prepared, from, to)?.let { answer ->
                                val street = VoxVietnameseStreet.restore(answer.text, part, from, to, completeInput = whole)
                                val scale = VoxChineseScale.restore(street, part, from, to, completeInput = whole)
                                VoxExactCount.restore(scale, part, from, to, completeInput = whole)
                            }
                        }
                    } finally { vox = null }
                }
            } else {
                check(model == "index")
                IndexEngine.open(path, mtp = prefs.getBoolean("mtpEnabled", true)).use { runtime ->
                    index = runtime
                    try {
                        translatePieces(text) { part, whole ->
                            val quality = whole && prefs.getBoolean("indexConditionalQuality", true)
                            val request = IndexRequest.qualityCandidate(part, from, to, quality)?.takeIf {
                                IndexRequest.fits(runtime.tokens(it).size, runtime.sourceTokenCount(it.text))
                            } ?: IndexRequest(part, to)
                            guard()
                            when (val answer = runtime.translate(request)) {
                                is TranslationResult.Success -> answer.text
                                TranslationResult.Cancelled -> throw CancellationException()
                                TranslationResult.Limit -> null
                                is TranslationResult.Failure -> error("Translation failed")
                            }
                        }
                    } finally { index = null }
                }
            }
        }.also { guard() }
    }

    /** An over-limit chunk is discarded completely and both halves retried. */
    private fun translatePieces(text: String, translate: (String, Boolean) -> String?): String {
        val output = StringBuilder()
        fun appendPiece(raw: String, whole: Boolean) {
            guard()
            val part = raw.trim()
            if (part.isEmpty()) return
            val answer = translate(part, whole)
            guard()
            if (answer == null) {
                val (left, right) = TextSegments.bisect(raw)
                appendPiece(left, false)
                appendPiece(right, false)
            } else {
                check(answer.isNotBlank())
                if (output.isNotEmpty()) output.append(if ('\n' in raw.takeWhile { it.isWhitespace() }) '\n' else ' ')
                output.append(answer.trim())
            }
        }
        appendPiece(text.trim(), true)
        // The selected range can include a space separating it from the next word.
        return text.takeWhile { it.isWhitespace() } + output + text.takeLastWhile { it.isWhitespace() }
    }

    fun cancel() {
        aborted = true
        media.cancel()
        system?.cancel()
        vox?.cancel()
        index?.cancel()
    }

    override fun close() {
        if (closed) return
        closed = true
        try { media.close() } finally { recognitionLease?.close(); recognitionLease = null }
    }
}
