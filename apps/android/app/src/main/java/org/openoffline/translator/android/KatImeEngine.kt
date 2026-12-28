package org.openoffline.translator.android

import android.app.ActivityManager
import android.app.Application
import android.os.SystemClock
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.inference.*
import java.io.Closeable
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicLong

/**
 * One IME worker owns this instance. Only cancel() crosses threads. Keep preview weights
 * between updates, never the audio, text or a reference to an Activity or editor.
 */
internal class KatImeEngine(private val app: Application) : Closeable {
    private val prefs = app.getSharedPreferences("kat", 0)
    private val packages = PackageDownloads.repository(app)
    private val calibration = RecognitionCalibration(app, packages)
    private val media = OfflineMedia()
    private val generation = AtomicLong()
    private var closed = false
    private var recognitionId: String? = null
    private var recognitionLease: Closeable? = null
    @Volatile private var system: SystemSpeechRecognizer? = null
    @Volatile private var vox: VoxEngine? = null
    @Volatile private var index: IndexEngine? = null

    var sourceCode = "ru"
        private set
    var targetCode = pair().let { it.other("ru") ?: it.second }
        private set

    private fun pair(): DialogPair {
        val first = prefs.getString("source", "ru").takeUnless { it == "auto" }
            ?: prefs.getString("manualSource", "ru") ?: "ru"
        val second = prefs.getString("target", "en") ?: "en"
        return if (first == second || first == "auto" || second == "auto") DialogPair("ru", "en")
        else DialogPair(first, second)
    }

    private fun memory() = ActivityManager.MemoryInfo().also {
        app.getSystemService(ActivityManager::class.java).getMemoryInfo(it)
    }

    private val translationModel get() = supportedTranslation(prefs.getString("translationModel", null))

    private fun plan(choice: String, repair: Boolean): LocalRecognitionPlan {
        val translation = translationPlanIdFor(translationModel, prefs.getString("deviceClass", null) == "strong")
        return LocalRecognitionPlan(packages, readLanguageSetup(prefs), pair().second, memory().totalMem,
            prefs.getFloat("deviceProjectionGflops", -1f), prefs.getBoolean("memorySaving", false),
            translation, choice, repair, calibration)
    }

    private fun guard(ticket: Long) {
        if (closed || generation.get() != ticket || Thread.currentThread().isInterrupted) throw CancellationException()
    }

    /** Verification is asynchronous on a cold process. Do not start a package transfer. */
    private fun awaitPackages(ticket: Long) {
        val deadline = SystemClock.elapsedRealtime() + 15_000
        while (!packages.restored.value) {
            guard(ticket)
            check(SystemClock.elapsedRealtime() < deadline) { "Package check timed out" }
            Thread.sleep(25)
        }
        guard(ticket)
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
        val ticket = generation.get()
        fun cancelled() = generation.get() != ticket || Thread.currentThread().isInterrupted
        guard(ticket)
        try {
            if (samples.isEmpty() || samples.all { it == 0f }) return ""
            val preference = prefs.getString("recognitionPreference", "automatic")!!
            if (preference == "system") {
                if (partial) return ""
                releaseRecognition()
                return SystemSpeechRecognizer(app, SystemSpeechRecognizer.InputMode.PACED_PIPE).use { local ->
                    system = local
                    try {
                        local.transcribe(samples, "ru", ::cancelled).text.trim().also { guard(ticket) }
                    } finally { system = null }
                }
            }
            awaitPackages(ticket)
            val choice = RecognitionRouting.restoredChoice(preference, prefs.getString("recognitionModel", null),
                legacy = prefs.getBoolean("setup.completed", false) && !prefs.contains("setup.asrPolicy") &&
                    packages.installedPath(RecognitionRouting.requiredId("auto")) == null)
            val repair = prefs.getBoolean("whisperDateTimeRepair", false)
            val plan = plan(choice, repair)
            val selected = checkNotNull(plan.recognitionPackageId("ru", "voice"))
            val automaticFluid = choice == "automatic" && selected == FluidExperimentPackage.ID
            val id = if (automaticFluid && samples.size > FluidSpeechExperiment.maxFrames)
                checkNotNull(RecognitionRouting.fluidLongFallback(plan.verifiedFluidFallbacks("ru"),
                    plan.baselineRecognitionPackageId("ru"))) else selected

            fun decode(modelId: String): String {
                guard(ticket)
                val pack = checkNotNull(RecognitionRouting.recommended(packages.catalog, "ru", modelId))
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
                val transcript = media.recognizeInstalled(app, pack, path, samples, "ru", repair && !partial, ::cancelled)
                guard(ticket)
                return transcript.text.trim()
            }

            val text = decode(id)
            if (!partial && automaticFluid && id == selected && FluidSpeechExperiment.requiresReview("ru", text)) {
                val alternate = RecognitionRouting.fluidReviewFallback(plan.verifiedFluidFallbacks("ru"),
                    plan.baselineRecognitionPackageId("ru"))
                if (alternate != null) {
                    try {
                        val retry = decode(alternate)
                        if (retry.isNotBlank() && !FluidSpeechExperiment.requiresReview("ru", retry))
                            return RecordingPreview.sentence(retry)
                    } catch (e: CancellationException) { throw e }
                    catch (_: Exception) { guard(ticket) }
                }
            }
            return if (partial) text else RecordingPreview.sentence(text)
        } finally {
            if (!partial) releaseRecognition()
        }
    }

    fun translate(text: String, fromVoice: Boolean = false): String {
        val ticket = generation.get()
        guard(ticket)
        require(text.isNotBlank() && '\u0000' !in text)
        releaseRecognition()
        val (from, to) = imeDirection(pair(), text, fromVoice)
        sourceCode = from
        targetCode = to
        awaitPackages(ticket)
        val model = checkNotNull(TranslationLanguages.resolveOffline(from, to, translationModel) { candidate ->
            translationPackageFor(candidate)?.let(packages::installedPath) != null
        })
        val id = checkNotNull(translationPackageFor(model))
        return packages.acquire(id).use {
            val path = checkNotNull(packages.installedPath(id)).path
            guard(ticket)
            if (model == "vox") {
                VoxEngine(path).use { runtime ->
                    vox = runtime
                    try {
                        translatePieces(text, ticket) { part, whole ->
                            val clock = VoxSpokenClock.prepare(part, from, to, allowUnpunctuatedEnd = whole)
                            val prepared = VoxDecimalInput.prepare(clock, from, to, completeInput = whole)
                            guard(ticket)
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
                        translatePieces(text, ticket) { part, whole ->
                            val quality = whole && prefs.getBoolean("indexConditionalQuality", true)
                            val request = IndexRequest.qualityCandidate(part, from, to, quality)?.takeIf {
                                IndexRequest.fits(runtime.tokens(it).size, runtime.sourceTokenCount(it.text))
                            } ?: IndexRequest(part, to)
                            guard(ticket)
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
        }.also { guard(ticket) }
    }

    /** An over-limit chunk is discarded completely and both halves retried. */
    private fun translatePieces(text: String, ticket: Long, translate: (String, Boolean) -> String?): String {
        val output = StringBuilder()
        fun appendPiece(raw: String, whole: Boolean) {
            guard(ticket)
            val part = raw.trim()
            if (part.isEmpty()) return
            val answer = translate(part, whole)
            guard(ticket)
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
        generation.incrementAndGet()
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

/** No system text classifier. The keyboard only inspects the text the user chose to translate. */
internal fun imeDirection(pair: DialogPair, text: String, fromVoice: Boolean): Pair<String, String> {
    if (fromVoice) return "ru" to (pair.other("ru") ?: pair.second)
    fun script(sample: String): String? {
        val russian = sample.count { it in 'А'..'я' || it == 'ё' || it == 'Ё' }
        val latin = sample.count { it in 'A'..'Z' || it in 'a'..'z' }
        return when {
            russian > latin && pair.other("ru") != null -> "ru"
            latin > russian && pair.other("en") == "ru" -> "en"
            else -> null
        }
    }
    // DialogPair skips very short inputs, including “Hi 5” or “Я”.
    val source = pair.detect(text, ::script) ?: if (pair.other("ru") == "en" &&
        text.count(Char::isLetter) < 4 && '@' !in text && "://" !in text) script(text) else null
    return pair.from(source ?: pair.first)
}
