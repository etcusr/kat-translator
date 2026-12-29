package org.openoffline.translator.android

import android.app.Application
import android.app.ActivityManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.*
import androidx.core.content.edit
import androidx.lifecycle.AndroidViewModel
import org.json.JSONArray
import org.json.JSONObject
import org.openoffline.translator.inference.*
import org.openoffline.translator.android.packages.*
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

data class TranslationEntry(val id:String,val original:String,val translated:String,val target:String,val time:Long,
    val source:String="auto",val kind:String="text",val audio:String?=null,val image:String?=null,val originalAudio:String?=null)

data class MissingVoice(val language:String,val packageId:String,val workspace:String)
internal class MissingVoiceException(val request:MissingVoice):IllegalStateException()

const val AUTO_TRANSLATION="auto"
internal const val INDEX9B_GB=5.78
internal const val PROBE_THERMAL_MARGIN=0.7
internal const val PROBE_CPU_EFFICIENCY=0.8
internal const val PROBE_GPU_EFFICIENCY=1.0
internal const val STRONG_TOKENS_PER_SECOND=8.0
internal fun requireVoicePath(packageId:String,language:String,workspace:String,path:File?):File =
    path ?: throw MissingVoiceException(MissingVoice(language,packageId,workspace))

/** Native models have a single worker owner. UI state updates always return to main. */
class TranslatorState(app:Application):AndroidViewModel(app) {
    private val prefs=app.getSharedPreferences("kat",0)
    private val worker=Executors.newSingleThreadExecutor()
    private val voiceLoader=Executors.newSingleThreadExecutor()
    private val playbackEpoch=java.util.concurrent.atomic.AtomicLong()
    private val main=Handler(Looper.getMainLooper())
    private val cancelled=AtomicBoolean(false)
    private val closed=AtomicBoolean(false)
    private val chat = ChatGPTConnection(app) { cancelled.get() || closed.get() }
    internal var planMode by mutableStateOf(PlanMode.entries.find { it.name==prefs.getString("chatgpt.mode",null) } ?: PlanMode.OFFLINE)
        private set
    internal val planEnabled get()=planMode!=PlanMode.OFFLINE
    internal var fastOnlineText by mutableStateOf(prefs.getBoolean("chatGPTFastText",true)); private set
    internal fun changeFastOnlineText(value:Boolean) {
        if(busy || recording || chatBusy || !planEnabled)return
        fastOnlineText=value
        prefs.edit().putBoolean("chatGPTFastText",value).apply()
    }
    internal var translationTone by mutableStateOf(TranslationTone.saved(prefs.getString(TranslationTone.preferenceKey,null)))
        private set
    internal val effectiveTranslationTone get()=translationTone.effective(planMode)
    internal fun chooseTranslationTone(value:TranslationTone) {
        if(busy || recording || chatBusy || planMode!=PlanMode.ONLINE)return
        translationTone=value
        prefs.edit().putString(TranslationTone.preferenceKey,value.preferenceValue).apply()
    }
    internal var chatConnected by mutableStateOf(false)
        private set
    internal var chatBusy by mutableStateOf(false)
        private set
    internal var chatNotice by mutableStateOf<String?>(null)
        private set
    private var planRevision=0
    private var imageRevision=-1

    internal var consent by mutableStateOf(PlanConsent(prefs.getBoolean("planContent", planEnabled), prefs.getBoolean("planTranscript", false)))
        private set
    internal val onlineVoice get() = planMode == PlanMode.ONLINE
    internal fun forgetConsent() {
        if (busy || recording || chatBusy) return
        consent = PlanConsent(false, false)
        choosePlan(PlanMode.OFFLINE)
    }

    internal fun choosePlan(value: PlanMode, confirmed: Boolean = false) {
        if (busy || recording || chatBusy) return
        if (consent.requires(value) && !confirmed) return
        if (confirmed) consent = consent.approve(value)
        planMode = value
        planRevision++
        if(sharedPhotoEntry && image!=null) resetSharedPhotoConfirmation()
        retry = null
        chatNotice = null
        chat.resume()
        prefs.edit().putString("chatgpt.mode",value.name).putBoolean("planContent",consent.content)
            .putBoolean("planTranscript",consent.transcript).apply()
        stopLiveCamera()
        automaticLoadAttempted = false
    }

    private fun explain(issue:PlanIssue)=when(issue) {
        PlanIssue.SIGN_IN -> text("Войдите через ChatGPT.")
        PlanIssue.DENIED -> text("Вход через ChatGPT не завершён.")
        PlanIssue.PERMISSION -> text("ChatGPT недоступен для этого аккаунта или региона.")
        PlanIssue.LIMIT -> text("Достигнут лимит ChatGPT. Проверьте лимиты приложения в ChatGPT.")
        PlanIssue.NETWORK -> text("Нет связи с ChatGPT. Проверьте подключение.")
        PlanIssue.INVALID -> text("Не удалось проверить ответ ChatGPT.")
        PlanIssue.UNAVAILABLE -> text("Подходящая модель ChatGPT недоступна.")
        PlanIssue.TOO_LARGE -> text("Слишком большой объём данных для онлайн-перевода.")
        PlanIssue.REFUSED -> text("ChatGPT отклонил запрос.")
    }

    internal fun chatLogin(logout:Boolean) {
        if(busy || recording || chatBusy)return
        if(logout)choosePlan(PlanMode.OFFLINE)
        chatBusy=true
        chatNotice=null
        work("ChatGPT") {
            val result=try {
                if(logout) {
                    if(chat.disconnect())null else text("Вы вышли на этом устройстве. Проверьте отключение Kat в настройках ChatGPT.")
                } else {
                    chat.signIn { url ->
                        ui {
                            if(!cancelled.get() && chatBusy)try {
                                val browser=android.content.Intent(android.content.Intent.ACTION_VIEW,Uri.parse(url))
                                browser.addCategory(android.content.Intent.CATEGORY_BROWSABLE)
                                browser.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                getApplication<Application>().startActivity(browser)
                            } catch(_:Exception) { chat.cancel() }
                        }
                    }
                    null
                }
            } catch(e:Exception) {
                if(logout)text("Не удалось выйти из ChatGPT. Повторите попытку.")
                else explain((e as? PlanException)?.issue ?: PlanIssue.DENIED)
            }
            val connected=chat.connected()
            ui {
                chatConnected=connected;chatNotice=result;chatBusy=false;planRevision++;retry=null
                if(logout && !connected) { consent=PlanConsent(false,false);planMode=PlanMode.OFFLINE
                    prefs.edit().remove("planContent").remove("planTranscript").remove("chatgpt.mode").apply() }
            }
        }
    }

    private fun planResult(original:String?,bitmap:Bitmap?,from:String,to:String,pair:DialogPair?=null,fastText:Boolean=false,preview:((String?)->Unit)?=null):PlanAnswer? {
        checkCancelled()
        if(!planEnabled)return null
        val started=System.nanoTime()
        try {
            check(consent.content)
            val result=chat.translate(original,bitmap,if(pair!=null)"auto" else from,to,pair,effectiveTranslationTone,fastText,preview)
            checkCancelled()
            require(result.source in TranslationLanguages.byId)
            result.networkTiming?.let { activeTiming?.online(it) }
            addTiming(ProcessingStage.TRANSLATION,(System.nanoTime()-started)/1e9)
            ui { if(!cancelled.get())chatNotice="ChatGPT" }
            return result
        } catch(e:Exception) {
            checkCancelled()
            if(e is ChooseDirection)throw e
            val issue=(e as? PlanException)?.issue ?: PlanIssue.INVALID
            val connected=chat.connected()
            val message=explain(issue)
            val fallback = planMode == PlanMode.AUTOMATIC && issue.fallback &&
                TranslationLanguages.canUseOffline(from, to, pair)
            ui { chatConnected=connected;chatNotice=if(fallback)text("Офлайн")+" · "+message else message }
            if(!fallback)throw IllegalStateException(message)
            if(!installed)throw IllegalStateException(text("Для работы без сети скачайте модель перевода."))
            return null
        }
    }

    private val translationResources = TranslationResources<IndexEngine, VoxEngine>()
    private val engine:IndexEngine? get()=translationResources.index
    internal var voxLoadCount = 0; private set
    private var vox: VoxEngine?
        get() = translationResources.vox
        set(value) { translationResources.vox = value }
    private var voxLease: AutoCloseable?
        get() = translationResources.voxLease
        set(value) { translationResources.voxLease = value }
    val modelReady get()=when(effectiveModel) {
        "vox" -> ready && vox != null
        else -> ready && engine != null
    }
    private val recognitionPreparation=RecognitionPreparation()
    private var recognitionRevision by mutableIntStateOf(0)
    private var inForeground by mutableStateOf(true)
    internal val foregroundActive get()=inForeground
    private var preparationGeneration by mutableIntStateOf(0)
    private fun recognitionKey(): String {
        val language = cameraSource
        val pack = if (useSystemRecognition()) null else recognizer(language)
        return RecognitionPreparation.key(language, recognitionPreference, pack?.id)
    }
    private val preparationRouteKey get()="$mode|$planMode|$currentSource|$target|$effectiveModel|${if (mode=="voice") recognitionKey() else ""}"
    internal val preparationKey get()="$preparationRouteKey|$preparationGeneration"
    val recognitionReady get():Boolean { recognitionRevision;return recognitionPreparation.isReady(recognitionKey()) }
    /** Valid installed assets make recording available even when native handles are cold.
     * Recognition/translation are loaded on the first actual request, not by a manual button. */
    val voiceCanStart get()=mode=="voice" && canRecord(cameraSource) &&
        (if(onlineVoice) chatConnected && consent.transcript else resolvedPairModel!=null)
    val voiceReady get()=voiceCanStart && recognitionReady &&
        (onlineVoice || modelReady || memorySaving)
    private fun requestWarmup() { automaticLoadAttempted=false;preparationGeneration++ }
    var preparingModel by mutableStateOf(false); private set
    var verificationProgress by mutableStateOf<Float?>(null); private set
    var preparationSeconds by mutableStateOf<Double?>(null);private set
    private var automaticLoadAttempted=false
    private var automaticPreparationAttemptKey:String?=null
    private val media=OfflineMedia()
    private val systemSpeech=SystemSpeechRecognizer(app)
    private val mlKitOcr=MlKitOcr()
    val systemRecognitionAvailable get()=android.os.Build.VERSION.SDK_INT>=33 && android.speech.SpeechRecognizer.isOnDeviceRecognitionAvailable(getApplication())
    val packages=PackageDownloads.repository(app)
    var allowCellular by mutableStateOf(DownloadAccess.allowCellular(app));private set
    var languageSetup by mutableStateOf(readLanguageSetup(prefs));private set
    fun changeAllowCellular(v:Boolean) { allowCellular=v;DownloadAccess.setAllowCellular(getApplication(),v) }
    fun saveLanguageSetup(setup:PackageLanguageSetup) {
        languageSetup=setup
        prefs.edit().putString("setup.primary",setup.primaryId).putString("setup.targets",setup.targetIds.joinToString(",")).putBoolean("setup.recognition",setup.recognition).putBoolean("setup.speech",setup.speech).putString("setup.extraPrimaries",setup.extraPrimaryIds.joinToString(",")).apply()
    }
    private val translationPlanId get() = translationPlanIdFor(translationModel, strongDevice)
    private val totalMemory = ActivityManager.MemoryInfo().also {
        app.getSystemService(ActivityManager::class.java).getMemoryInfo(it)
    }.totalMem
    private fun policy(request:String) = SpeechPolicy(totalMemory,deviceProjectionGflops,memorySaving).select(request)
    val setupRecognizer get() = RecognitionRouting.restoredChoice(recognitionPreference, selectedRecognition(),
        legacy = setupCompleted && !prefs.contains("setup.asrPolicy") &&
            packages.installedPath(RecognitionRouting.requiredId("auto")) == null)
    fun applyLanguageSetup(setup: PackageLanguageSetup, choice: String) {
        if (setup.recognition && choice in RecognitionRouting.preferences) {
            if (choice != recognitionPreference || selectedRecognition() != null || setupRecognizer != choice) {
                changeRecognitionPreference(choice)
            }
        }
        saveLanguageSetup(setup)
        markSetupCompleted()
    }
    private val calibration by lazy { RecognitionCalibration(getApplication<Application>(),packages) }
    private val calibrationCancelled=java.util.concurrent.atomic.AtomicBoolean(false)
    private var calibrationRevision by mutableIntStateOf(0)
    @Volatile private var calibrationSetupVisible=false
    private val probeCancelled=java.util.concurrent.atomic.AtomicBoolean(false)
    private val calibrationPending=ArrayDeque<String>()
    var calibrating by mutableStateOf(false);private set
    var calibrationProgress by mutableStateOf("");private set
    var calibrationLanguage by mutableStateOf<String?>(null);private set
    var calibrationMessage by mutableStateOf<String?>(null);private set
    internal var calibrationRuns=0;private set
    internal val currentCalibration get()=savedCalibration(currentSource)
    /** Scope real tests to the Quick Setup lifetime. No rendering, route switch,
     * package arrival or foreground transition can start a benchmark. */
    internal fun enterCalibrationSetup() { calibrationSetupVisible=true }
    internal fun leaveCalibrationSetup() {
        calibrationSetupVisible=false
        calibrationCancelled.set(true);probeCancelled.set(true);calibrationPending.clear()
    }
    private fun recognitionPlan(): LocalRecognitionPlan {
        calibrationRevision
        return LocalRecognitionPlan(packages, languageSetup, target, totalMemory, deviceProjectionGflops,
            memorySaving, translationPlanId, setupRecognizer, whisperDateTimeRepair, calibration)
    }
    private fun calibrationCandidates(from: String) = recognitionPlan().calibrationCandidates(from)
    internal fun savedCalibration(from: String) = recognitionPlan().savedCalibration(from)
    internal fun canTestRecognition(from:String)=from in CalibrationPolicy.languages && fluidDeviceEligible &&
        packages.restored.value && calibrationCandidates(from).size>=2
    private fun calibrationSafe():Boolean {
        val info=ActivityManager.MemoryInfo();getApplication<Application>().getSystemService(ActivityManager::class.java).getMemoryInfo(info)
        return !info.lowMemory && info.availMem>=2_000_000_000L &&
            getApplication<Application>().getSystemService(android.os.PowerManager::class.java).currentThermalStatus<android.os.PowerManager.THERMAL_STATUS_MODERATE
    }
    internal fun startRecognitionTestsInSetup(languages:List<String>) {
        if(!calibrationSetupVisible || calibrating || probing || busy || recording)return
        calibrationPending.clear()
        calibrationPending.addAll(languages.distinct().filter(::canTestRecognition))
        calibrationPending.removeFirstOrNull()?.let(::testRecognitionInSetup)
    }
    private fun testRecognitionInSetup(from:String) {
        if(!calibrationSetupVisible || !canTestRecognition(from) || recording || busy || probing || calibrating ||
            !inForeground || playing)return
        calibrationLanguage=from
        if(!calibrationSafe()) {
            calibrationPending.clear()
            calibrationMessage=text("Недостаточно свободной памяти или устройство нагрето. Повторите проверку позже.","Not enough free memory or the device is warm. Try again later.")
            return
        }
        val models=calibrationCandidates(from)
        val key=calibration.key(from,totalMemory,models,whisperDateTimeRepair)
        val baseline=baselineRecognitionPackageId(from,"automatic")
        val repair=whisperDateTimeRepair
        calibrationCancelled.set(false);calibrating=true;calibrationRuns++;calibrationMessage=null
        worker.execute {
            // Release idle production caches; the trial uses independent handles.
            releaseTranslation();releaseRecognition();media.releaseSpeech()
            var lastSafety=0L;var safe=true
            val result=try {
                calibration.run(from,key,models,baseline,repair,
                    { val now=android.os.SystemClock.elapsedRealtime()
                      if(now-lastSafety>=500L) { safe=calibrationSafe();lastSafety=now }
                      calibrationCancelled.get() || closed.get() || !safe },
                    { number,total->ui { calibrationProgress="$number / $total" } })
            } catch(_:Exception){null}
            ui {
                val completed=result!=null && !calibrationCancelled.get() && !busy && !recording &&
                    calibrationSetupVisible && inForeground &&
                    calibration.key(from,totalMemory,calibrationCandidates(from),whisperDateTimeRepair)==key
                if(completed) {
                    val prior=recognitionKey()
                    calibration.save(from,result);calibrationRevision++
                    if(prior!=recognitionKey())invalidateRecognition()
                    calibrationMessage=if(result.winner==null)text("Ни одна модель не прошла проверку качества.","No model passed the quality check.") else null
                } else calibrationMessage=text("Проверка не завершена. Предыдущий результат сохранён.","Test incomplete. Previous result retained.")
                calibrating=false;calibrationProgress=""
                if(completed)calibrationPending.removeFirstOrNull()?.let(::testRecognitionInSetup)
                else calibrationPending.clear()
                if(!calibrating)requestWarmup()
            }
        }
    }
    internal fun cancelRecognitionTest() {calibrationCancelled.set(true);calibrationPending.clear()}
    val fluidDeviceEligible get() = !memorySaving && totalMemory>=5_500_000_000L
    val automaticRecognitionRequested get() = setupRecognizer=="automatic" && selectedRecognition()==null
    val effectiveRecognitionPackage get()=recognizer(currentSource)
    fun fluidRecommendationFor(languages:Set<String>,requestAuto:Boolean=automaticRecognitionRequested):Boolean =
        requestAuto && fluidDeviceEligible && languages.any { it in RecognitionRouting.fluidAutoLanguages }
    fun compactRecognition(choice: String) = policy(choice) == RecognitionRouting.ECONOMY
    fun setupPlan(setup: PackageLanguageSetup = languageSetup, choice: String = setupRecognizer) =
        setup.plan(packages.catalog, if (setup.speech) setup.languages.mapNotNull { language ->
            selectedVoice(language)?.let { language to it }
        }.toMap() else emptyMap(),
            translationPlanId, installedIDs = packages.catalog.filter { packages.installedPath(it.id) != null }.map { it.id }.toSet(),
            recognitionChoice = policy(choice), onlineOnly = onlineVoice, automaticRecognition = choice=="automatic")
    fun voiceSelection()=voicesByLanguage.keys.mapNotNull { id ->
        selectedVoice(id)?.let { id to it }
    }.toMap()
    private val recorderHandle = lazy { PcmRecorder(speechDetector(app).path) }
    private val recorder by recorderHandle
    private fun discardRecorderIfStarted() { if (recorderHandle.isInitialized()) recorder.discard() }
    private val player=SpeechPlayer(app)
    internal val playbackGain get()=player.appliedGain
    internal val speechRuntimeTiming get()=media.lastSpeechTiming
    internal val speechPlaybackMetrics get()=player.metrics
    internal val recognitionLoads get()=media.recognitionLoads
    internal val recognitionRuntime get()=media.recognitionRuntime
    internal val voiceLoads get()=media.voiceLoads
    private val modelFile=File(app.getExternalFilesDir(null),"Index-Translate-9B.Q4_K_M.gguf")
    private val archiveDir=File(app.filesDir,"history").apply { mkdirs() }
    private val historyMedia=org.openoffline.translator.android.history.HistoryMedia(archiveDir)
    private val exports=ShareExports(File(app.cacheDir,"exports"))
    private var activeMode by mutableStateOf("voice")
    var mode:String
        get()=activeMode
        set(value) {
            if(value==activeMode)return
            require(value in setOf("voice","text","camera"))
            val leavingVoice=activeMode=="voice"
            activeMode=value
            if(leavingVoice) {
                if(recording)discardRecording()
                cancel();invalidateRecognition()
            }
            if(value=="voice" && automaticLoad && !memorySaving && (setupCompleted || !needsFirstSetup)) {
                if(inForeground) { if(busy)recognitionPreparation.defer(recognitionKey()) else requestWarmup() }
            }
        }
    var previousMode="voice"
    // Each workspace owns its content, so voice replay/share never uses text-tab audio.
    private val inputs=mutableStateMapOf("text" to "", "voice" to "", "camera" to "")
    private val outputs=mutableStateMapOf("text" to "", "voice" to "", "camera" to "")
    var onlineTextPreview by mutableStateOf<String?>(null); private set
    private var offlineTextPreview by mutableStateOf<String?>(null)
    val provisionalTextPreview get()=onlineTextPreview ?: offlineTextPreview
    // A user edit invalidates all pending previews, playback and completion for the old draft.
    private var translatingDraft=false
    var input:String get()=inputs[mode].orEmpty(); set(value) {
        if(mode=="text" && inputs[mode]!=value) {
            if(playing && playbackKey?.startsWith("text:")==true)stopPlayback()
            if(translatingDraft && !cancelled.get()) {
                cancel()
                outputs["text"]=""
                reviewOutput.remove("text")
                timings.remove("text")
                firstTokens.remove("text")
            }
            onlineTextPreview=null;offlineTextPreview=null;detectedSource=null
            if(missingPackage?.workspace=="text")missingPackage=null
        }
        inputs[mode]=value;translatedAudio.remove(mode);audioRevision++
        directions.remove(mode);retry=null
        if(mode=="voice")importedAudioRetry=null
    }
    /** Return only a completed translation of the exact selection supplied by the editor. */
    internal fun replacementFor(selection: String): String? {
        if (mode != "text" || busy || recording || provisionalTextPreview != null ||
            directions["text"] == null || selection != input || output.isBlank()) return null
        // Preserve the whitespace at both selection boundaries even if the model strips it.
        val result = selection.takeWhile(Char::isWhitespace) + output.trim() + selection.takeLastWhile(Char::isWhitespace)
        // Leave room for the activity result envelope. Copy remains available for a large text.
        return result.takeIf { it.length * 2L + 1024 <= android.os.IBinder.getSuggestedMaxIpcSizeBytes() }
    }
    private val reviewOutput = mutableStateMapOf<String,String>()
    val checkAmounts get() = output.isNotBlank() && reviewOutput[mode] == output
    var output:String get()=outputs[mode].orEmpty(); set(value) { outputs[mode]=value;reviewOutput.remove(mode);if(mode=="voice")importedAudioRetry=null }
    var source by mutableStateOf(prefs.getString("source","ru")!!)
    private var manualSource=prefs.getString("manualSource","ru")!!
    val cameraSource get()=if(source=="auto")manualSource.takeUnless { it=="auto" || it.isBlank() } ?: "ru" else source
    val currentSource get()=if(mode!="text")cameraSource else source
    var target by mutableStateOf(prefs.getString("target","en")!!)
    private val detectedSources=mutableStateMapOf<String,String>()
    var detectedSource:String?
        get()=detectedSources[mode]
        private set(value) {
            if(value==null)detectedSources.remove(mode) else detectedSources[mode]=value
        }
    var twoWay by mutableStateOf(prefs.getBoolean("dialog.twoWay", true))
        private set
    private val directions = mutableStateMapOf<String,Pair<String,String>>()
    val resultSource get() = directions[mode]?.first ?: currentSource
    val resultTarget get() = directions[mode]?.second ?: target
    internal val dialog get() = if(twoWay && currentSource != "auto" && currentSource != target)
        DialogPair(currentSource,target) else null
    private data class Retry(val mode:String,val pair:DialogPair,val online:Boolean,val version:Int)
    private var retry by mutableStateOf<Retry?>(null)
    private var importedAudioRetry by mutableStateOf<ImportedAudioRetry?>(null)
    internal val importedRetrySource get() = importedAudioRetry?.takeIf {
        mode=="voice" && !busy && !recording && it.valid(dialog,directions["voice"],planRevision,originalAudio!=null,outputs["voice"].orEmpty().isNotBlank())
    }?.source
    internal val pendingPair get() = retry?.takeIf { it.mode == mode && it.pair == dialog && it.version==planRevision }?.pair
    fun changeTwoWay(enabled:Boolean) {
        if (recording || busy) return
        if(mode=="camera")stopLiveCamera()
        val priorKey=recognitionKey()
        calibrationCancelled.set(true);twoWay=enabled;bool("dialog.twoWay",enabled);retry=null;importedAudioRetry=null
        if(recognitionKey()!=priorKey)invalidateRecognition()
    }
    private fun rememberDirection(workspace:String,from:String,to:String) {
        directions[workspace]=from to to
        if(workspace=="voice")importedAudioRetry=null
        if (mode==workspace) detectedSource=from.takeUnless { it=="auto" }
        retry=null
    }
    var recognitionBackend by mutableStateOf<String?>(null); private set
    var recognitionRouteNotice by mutableStateOf<String?>(null); private set
    var busy by mutableStateOf(false); private set
    var ready by mutableStateOf(false); private set
    private fun modelInstalled(model:String)=when(model) {
        "vox" -> packages.installedPath(PackageCatalog.VOX_ID)!=null
        "index" -> modelFile.isFile
        else -> false
    }
    val installed get()=if(translationModel==AUTO_TRANSLATION)modelInstalled("vox") || modelInstalled("index") else modelInstalled(translationModel)
    /** Device class from the memory probe. */
    var deviceClass by mutableStateOf(prefs.getString("deviceClass",null)); private set
    var deviceBandwidth by mutableStateOf(prefs.getFloat("deviceBandwidthGbps",0f)); private set
    val strongDevice get()=deviceClass=="strong"
    fun resolveModel(from:String,to:String):String? =
        TranslationLanguages.resolveOffline(from, to, translationModel, ::modelInstalled)
    private val accuracyProbePassed get() =
        !probing && deviceClass=="strong" &&
            prefs.getString("probeKey",null)==probeKey && prefs.getString("deviceClass",null)=="strong" &&
            deviceBandwidth>0 && deviceGpuGbps>0 && deviceProjectionGflops>0 &&
            deviceEstimate9B>=STRONG_TOKENS_PER_SECOND && totalMemory>=11_500_000_000L
    internal val qualitySwitch get(): TranslationQualitySwitch {
        // Package lookups perform filesystem checks. A hidden or disabled switch needs none.
        val passed=accuracyProbePassed
        val online=planMode==PlanMode.ONLINE
        val blocked=busy || recording || chatBusy || probing
        val eligible=passed && !online && !blocked && packages.restored.value &&
            TranslationLanguages.canPrepareVox(pairSource,target) && TranslationLanguages.canUseOffline(pairSource,target)
        val indexReady=eligible && modelInstalled("index") && packages.installedPath(PackageCatalog.INDEX_ID)!=null
        return TranslationQualitySwitch.resolve(passed,translationModel=="index",indexReady,
            compactReady=indexReady && modelInstalled("vox"),online=online,busy=blocked)
    }
    fun changeTranslationAccuracy(enabled:Boolean) {
        val option=qualitySwitch
        if(!option.enabled || enabled==option.checked)return
        selectTranslation(if(enabled)"index" else "vox")
    }
    internal val pairSource get()=if(currentSource=="auto")detectedSource ?: "auto" else currentSource
    val resolvedPairModel:String? get()=TranslationLanguages.initialModel(pairSource,target,translationModel,::modelInstalled)
    val effectiveModel:String get() = resolvedPairModel ?: if (
        (translationModel == "vox" || translationModel == AUTO_TRANSLATION) &&
        TranslationLanguages.canPrepareVox(pairSource, target) &&
        packages.catalog.any { it.id == PackageCatalog.VOX_ID }
    ) "vox" else "index"
    val indexModel get()=effectiveModel in PackageCatalog.INDEX_MODELS
    private var engineModel:String?=null
    val mtpActive get()=effectiveModel=="index" && mtp
    var status by mutableStateOf(""); private set
    /** Index output is growing in place: the full-screen progress overlay gives way to a compact bar. */
    var streamingOutput by mutableStateOf(false); private set
    var error by mutableStateOf<String?>(null); private set
    var missingVoice by mutableStateOf<MissingVoice?>(null);private set
    /** Survives the download it starts, so its notice can show progress until the package is installed. */
    var missingPackage by mutableStateOf<MissingPackage?>(null);private set
    private val timings=mutableStateMapOf<String,ProcessingTiming>()
    val timing get()=timings[mode]
    val seconds get()=timing?.translation
    @Volatile private var activeTiming:ProcessingTimer?=null
    @Volatile private var timingWorkspace:String?=null
    private fun addTiming(stage:ProcessingStage,elapsed:Double) {
        activeTiming?.add(stage,elapsed)
        val snapshot=activeTiming?.snapshot() ?: return
        val workspace=timingWorkspace ?: return
        ui { if (!cancelled.get()) timings[workspace]=snapshot }
    }
    private fun publishFirstToken(elapsed: Double) {
        val workspace = timingWorkspace ?: return
        ui { if (!cancelled.get()) firstTokens[workspace] = elapsed }
    }
    private inline fun <T> measure(stage:ProcessingStage,block:()->T):T {
        val start=System.nanoTime()
        try { return block() } finally { addTiming(stage,(System.nanoTime()-start)/1e9) }
    }
    private val firstTokens=mutableStateMapOf<String,Double?>()
    var firstToken:Double? get()=firstTokens[mode];private set(value) { firstTokens[mode]=value }
    var segmentIndex by mutableIntStateOf(0); private set
    var segmentCount by mutableIntStateOf(0); private set
    var interfaceLanguage by mutableStateOf(prefs.getString("interfaceLanguage","system")!!); private set
    val uiLanguage get()=UiStrings.language(interfaceLanguage, android.os.LocaleList.getDefault().let { list -> (0 until list.size()).map { list[it].toLanguageTag() } })
    fun text(ru:String,en:String?=null,vararg args:Any?)=UiStrings.text(ru,en,uiLanguage,*args)
    fun languageName(id:String)=TranslationLanguages.byId[id]?.let { UiStrings.languageName(id,it.russian,it.english,uiLanguage) } ?: id
    var favorites by mutableStateOf(prefs.getStringSet("favoriteLanguages",setOf("ru","en"))!!.toSet()); private set
    var recordHistory by mutableStateOf(prefs.getBoolean("historyRecordText",true)); private set
    var recordAudio by mutableStateOf(prefs.getBoolean("historyRecordAudio",true)); private set
    var recordImages by mutableStateOf(prefs.getBoolean("historyRecordImages",true)); private set
    var showTechnical by mutableStateOf(prefs.getBoolean("showTechnicalInfo",false)); private set
    var memorySaving by mutableStateOf(prefs.getBoolean("memorySaving",false)); private set
    var mtp by mutableStateOf(prefs.getBoolean("mtpEnabled",true)); private set
    private var automaticSpeechVoice by mutableStateOf(prefs.getBoolean("automaticSpeechVoice",prefs.getBoolean("automaticSpeech",true)))
    private var automaticSpeechText by mutableStateOf(prefs.getBoolean("automaticSpeechText",false))
    val automaticSpeech get()=if(mode=="voice")automaticSpeechVoice else automaticSpeechText
    var translationModel by mutableStateOf(supportedTranslation(prefs.getString("translationModel", null)))
        private set
    init {
        val previous = prefs.getString("translationModel", null)
        if (previous != null && previous != translationModel) {
            prefs.edit {
                putString("translationModel", translationModel)
                if (prefs.getString("unfinishedAutomaticModelLoad", null) == previous)
                    remove("unfinishedAutomaticModelLoad")
            }
        }
    }
    var wayuVoice by mutableStateOf(prefs.getString("wayuVoice","m_elderly_deep")!!); private set
    var automaticLoad by mutableStateOf(prefs.getBoolean("automaticModelLoad",true)); private set
    var recognitionPreference by mutableStateOf(prefs.getString("recognitionPreference","automatic")!!);private set
    var whisperDateTimeRepair by mutableStateOf(prefs.getBoolean("whisperDateTimeRepair",false)); private set
    var recordingPreprocessing by mutableStateOf(prefs.getBoolean("recordingPreprocessing",true)); private set
    var recordingVerification by mutableStateOf(prefs.getBoolean("recordingPreviewVerification",true)); private set
    var previewProcessing by mutableStateOf(false); private set
    var previewMessage by mutableStateOf<String?>(null); private set
    @Volatile private var recordingPreview:RecordingPreview?=null
    var recordingMode by mutableStateOf(prefs.getString("recordingMode","toggle")!!); private set
    var silenceSeconds by mutableIntStateOf(prefs.getInt("recordingSilenceSeconds",4)); private set
    var recordingMinutes by mutableIntStateOf(prefs.getInt("recordingLimitMinutes",10)); private set
    var speed by mutableFloatStateOf(prefs.getFloat("playbackSpeed",1f).takeIf { it in listOf(1f,1.25f,1.5f,2f) } ?: 1f); private set
    var historyCount by mutableIntStateOf(prefs.getInt("historyCount",100)); private set
    var historyDays by mutableIntStateOf(prefs.getInt("historyDays",30)); private set
    var audioCount by mutableIntStateOf(prefs.getInt("audioCount",10)); private set
    var imageCount by mutableIntStateOf(prefs.getInt("imageCount",20)); private set
    var audioDays by mutableIntStateOf(prefs.getInt("audioDays",30)); private set
    var imageDays by mutableIntStateOf(prefs.getInt("imageDays",30)); private set
    var history by mutableStateOf<List<TranslationEntry>>(emptyList()); private set
    var recording by mutableStateOf(false); private set
    var recordingPaused by mutableStateOf(false); private set
    var recordingMillis by mutableLongStateOf(0); private set
    internal var microphoneActivity by mutableStateOf(MicrophoneActivity.quiet); private set
    internal fun activeMicrophone(id: String?) = recording && (id == null || id == activeRecordingSource)
    var playing by mutableStateOf(false); private set
    var playbackPaused by mutableStateOf(false); private set
    var playingFile by mutableStateOf<String?>(null); private set
    private var filePlayer:android.media.MediaPlayer?=null
    private var activePreview:String?=null
    private var playbackKey by mutableStateOf<String?>(null)
    private val previews=app.assets.list("VoicePreviews").orEmpty().toSet()
    var image by mutableStateOf<Bitmap?>(null); private set
    internal var sharedPhotoEntry by mutableStateOf(false); private set
    internal var sharedPhotoPending by mutableStateOf(false); private set
    var cameraNotice by mutableStateOf<String?>(null); private set
    var ocrBlocks by mutableStateOf<List<OcrBlock>>(emptyList()); private set
    var translatedBlocks by mutableStateOf<List<String>>(emptyList()); private set
    private val translatedAudio=mutableStateMapOf<String,SpeechAudio>()
    private val historyTargets=java.util.concurrent.ConcurrentHashMap<String,Triple<String,String,String>>()
    private var originalAudio by mutableStateOf<SpeechAudio?>(null)
    var audioRevision by mutableIntStateOf(0); private set
    val hasTranslatedAudio get()=translatedAudio.containsKey(mode)
    val hasOriginalAudio get()=originalAudio!=null && mode=="voice"
    private var quietMillis=0L
    private var activeRecordingSilence=4
    private var activeRecordingHold=false
    private var activeRecordingLimit=10
    private var activeRecordingSource="auto"
    private var activeRecordingTarget="en"
    private var activeRecordingSpeak=true
    private var lastRecordingTick=0L
    init {
        worker.execute { val value=chat.connected();ui { chatConnected=value } }
        restoreHistory()
        worker.execute { exports.prune() }
        // KatApp observes package restoration and starts warmup after construction.
        // A second activity can receive an already-restored repository synchronously.
    }
    val needsFirstSetup get() = !installed || (modelInstalled("vox") && !prefs.contains("translationModel") &&
        !prefs.contains("source") && !prefs.contains("setup.completed"))
    fun tryAutomaticPrepare() {
        if(probing || calibrating || !inForeground || (!setupCompleted && needsFirstSetup))return
        if(!automaticLoad || memorySaving || !packages.restored.value || busy || recording || mode=="camera" ||
            packages.states.value.values.any { it.busy })return
        if(mode=="text" && planEnabled)return
        if(mode=="voice" && !voiceCanStart)return
        val remote = mode=="voice" && onlineVoice
        if(!remote && resolvedPairModel==null)return
        // At most one idle warmup per foreground/route generation. Package/calibration
        // changes can change the route; low-memory release deliberately does not.
        val key=preparationKey
        if(automaticPreparationAttemptKey!=key) {
            automaticLoadAttempted=false
            automaticPreparationAttemptKey=key
        }
        if(automaticLoadAttempted || ((remote || modelReady) && (mode!="voice" || recognitionReady)))return
        val info=ActivityManager.MemoryInfo()
        getApplication<Application>().getSystemService(ActivityManager::class.java).getMemoryInfo(info)
        if(info.lowMemory || info.availMem<info.threshold*2 ||
            getApplication<Application>().getSystemService(android.os.PowerManager::class.java).currentThermalStatus>=android.os.PowerManager.THERMAL_STATUS_MODERATE)return
        automaticLoadAttempted=true
        if(prefs.getString("unfinishedAutomaticModelLoad",null)==translationModel) {
            error=text("Предыдущая автозагрузка прервалась. Модель будет загружена при следующем запросе.",
                "Previous automatic preparation was interrupted. The model will load on the next request.")
            return
        }
        prefs.edit().putString("unfinishedAutomaticModelLoad",translationModel).apply()
        prepare()
    }
    /** Profile this device once for each runtime generation, without model files or a microphone.
     * CPU memory reads and a Vulkan Q4_K matrix-vector test estimate translation throughput.
     * Recognition has a separate CPU path. Never extrapolate it from GPU bandwidth. */
    private val probeKey="2/${android.os.Build.DEVICE}/${android.os.Build.VERSION.SDK_INT}/$totalMemory"
    var probing by mutableStateOf(false); private set
    internal var deviceStage by mutableStateOf(DeviceStage.MEMORY); private set
    var deviceGpuGbps by mutableStateOf(prefs.getFloat("deviceGpuGbps",0f)); private set
    var deviceEstimate9B by mutableStateOf(prefs.getFloat("deviceEstimate9B",0f)); private set
    var deviceProjectionGflops by mutableStateOf(prefs.getFloat("deviceProjectionGflops",-1f)); private set
    // The UI describes the last attempt even when model selection retains an older, valid profile.
    internal var probeSamples by mutableStateOf(deviceSamples(
        deviceBandwidth.toDouble(), deviceGpuGbps.toDouble(), deviceProjectionGflops.toDouble()
    )); private set
    var probeIncomplete by mutableStateOf(false); private set
    fun runDeviceProbe() {
        if(!calibrationSetupVisible || probing || calibrating || busy || recording || chatBusy)return
        calibrationCancelled.set(true)
        probeCancelled.set(false);deviceStage=DeviceStage.MEMORY
        probing=true
        worker.execute { probeDevice() }
    }
    private fun probeDevice() {
        fun sample(test:()->Double):Double = try { if(probeCancelled.get() || !calibrationSetupVisible)-1.0 else test().takeIf { it.isFinite() } ?: -1.0 }
            catch(_:Exception) { -1.0 } catch(_:LinkageError) { -1.0 }
        releaseTranslation()
        val memory=sample { IndexEngine.readBandwidthGbps(1.0) }
        ui { deviceStage=DeviceStage.TRANSLATION }
        val gpu=sample { IndexEngine.gpuMatvecGbps(1.35) }
        ui { deviceStage=DeviceStage.SPEECH }
        val speech=sample { OfflineMedia.speechProjectionGflops() }
        val power=getApplication<Application>().getSystemService(android.os.PowerManager::class.java)
        val hot=power.currentThermalStatus>=android.os.PowerManager.THERMAL_STATUS_MODERATE
        val estimate=PROBE_THERMAL_MARGIN*maxOf(if(gpu>0)PROBE_GPU_EFFICIENCY*gpu/INDEX9B_GB else 0.0,if(memory>0)PROBE_CPU_EFFICIENCY*memory/INDEX9B_GB else 0.0)
        val value=if(estimate>=STRONG_TOKENS_PER_SECOND && totalMemory>=11_500_000_000L)"strong" else "weak"
        ui {
            probeSamples = deviceSamples(memory, gpu, speech)
            val valid=probeSamples.values.none { it == null } && inForeground && calibrationSetupVisible && !probeCancelled.get() && !hot
            probeIncomplete=!valid
            if(valid || (deviceClass==null && calibrationSetupVisible && !probeCancelled.get())) {
                val previous=recognitionKey()
                deviceClass=value
                deviceBandwidth=memory.toFloat()
                deviceGpuGbps=gpu.toFloat()
                deviceEstimate9B=estimate.toFloat()
                deviceProjectionGflops=speech.toFloat()
                if(valid)prefs.edit().putString("deviceClass",value)
                    .putFloat("deviceBandwidthGbps",deviceBandwidth).putFloat("deviceGpuGbps",deviceGpuGbps)
                    .putFloat("deviceProjectionGflops",deviceProjectionGflops)
                    .putFloat("deviceEstimate9B",deviceEstimate9B).putString("probeKey",probeKey).apply()
                if(previous!=recognitionKey())invalidateRecognition()
            }
            automaticLoadAttempted=false
            probing=false
        }
    }
    fun estimatedIndexSpeed() = deviceEstimate9B.takeIf { it > 0f }?.toDouble()
    var setupCompleted by mutableStateOf(prefs.getBoolean("setup.completed",false)); private set
    fun markSetupCompleted() {
        prefs.edit {
            putBoolean("setup.asrPolicy", true)
            putBoolean("setup.completed", true)
        }
        setupCompleted = true
    }
    private fun bool(key:String,value:Boolean) { prefs.edit().putBoolean(key,value).apply() }
    fun changeInterfaceLanguage(value:String) { interfaceLanguage=value.takeIf { it in UiStrings.supportedLanguages } ?: "system"; prefs.edit().putString("interfaceLanguage",interfaceLanguage).apply() }
    fun toggleFavorite(id:String) { favorites=if(id in favorites)favorites-id else favorites+id;prefs.edit().putStringSet("favoriteLanguages",favorites).apply() }
    fun setHistory(v:Boolean) { recordHistory=v;bool("historyRecordText",v) }
    fun changeRecordAudio(v:Boolean) { recordAudio=v;bool("historyRecordAudio",v) }
    fun changeRecordImages(v:Boolean) { recordImages=v;bool("historyRecordImages",v) }
    fun selectTranslation(value:String) {
        if (supportedTranslation(value) != value) return
        if(busy || recording || value==translationModel)return
        if(mode=="camera")stopLiveCamera()
        translationModel=value
        missingPackage=null
        automaticLoadAttempted=false
        prefs.edit {
            putString("translationModel", value)
        }
        unload()
    }
    fun selectWayu(value:String) { translatedAudio.clear();audioRevision++;wayuVoice=value;prefs.edit().putString("wayuVoice",value).apply();stopPlayback() }
    fun setTechnical(v:Boolean) { showTechnical=v;bool("showTechnicalInfo",v) }
    fun changeAutomaticSpeech(v:Boolean) { if(mode=="voice") { automaticSpeechVoice=v;bool("automaticSpeechVoice",v) } else { automaticSpeechText=v;bool("automaticSpeechText",v) } }
    fun changeAutomaticLoad(v: Boolean) {
        automaticLoad = v
        bool("automaticModelLoad", v)
        // Preserve the preference, but do not load weights that memory saving would immediately release.
        if(v)requestWarmup()
    }
    fun changeMtp(v:Boolean) { mtp=v;bool("mtpEnabled",v);unload();requestWarmup() }
    fun changeMemorySaving(v:Boolean) { if(v)calibrationCancelled.set(true);memorySaving=v;bool("memorySaving",v);if(v && !busy)unload() else if(!v)requestWarmup() }
    fun changeRecognitionPreference(v: String) {
        require(v in RecognitionRouting.preferences)
        calibrationCancelled.set(true)
        invalidateRecognition()
        recognitionPreference = v
        prefs.edit {
            putString("recognitionPreference", v)
            remove("recognitionModel")
            putBoolean("setup.asrPolicy", true)
        }
        audioRevision++
    }
    fun changeWhisperDateTimeRepair(v:Boolean) { whisperDateTimeRepair=v;bool("whisperDateTimeRepair",v) }
    fun changeRecordingPreprocessing(v:Boolean) { recordingPreprocessing=v;bool("recordingPreprocessing",v) }
    fun changeRecordingVerification(v:Boolean) { recordingVerification=v;bool("recordingPreviewVerification",v) }
    fun changeRecordingMode(v:String) { recordingMode=v;prefs.edit().putString("recordingMode",v).apply() }
    fun setSilence(v:Int) { silenceSeconds=v.coerceIn(1,30);prefs.edit().putInt("recordingSilenceSeconds",silenceSeconds).apply() }
    fun setRecordingLimit(v:Int) { recordingMinutes=v.coerceIn(1,30);prefs.edit().putInt("recordingLimitMinutes",recordingMinutes).apply() }
    fun cycleSpeed() { val values=listOf(1f,1.25f,1.5f,2f);setPlaybackSpeed(values[(values.indexOf(speed)+1)%values.size]) }
    fun setPlaybackSpeed(value:Float) {
        require(value in listOf(1f,1.25f,1.5f,2f))
        speed=value;prefs.edit().putFloat("playbackSpeed",speed).apply()
        try {
            player.setSpeed(speed)
            filePlayer?.let { file -> file.playbackParams=android.media.PlaybackParams().setSpeed(speed).setPitch(1f);if(playbackPaused)file.pause() }
        } catch(e:Exception) { error=e.message }
    }
    fun setHistoryLimits(count:Int=historyCount,days:Int=historyDays,applyCleanup:Boolean=true) =
        setRetention(count,days,audioCount,audioDays,imageCount,imageDays,applyCleanup)
    fun setMediaLimits(kind:String,count:Int,days:Int,applyCleanup:Boolean=true) {
        if(kind=="audio")setRetention(historyCount,historyDays,count,days,imageCount,imageDays,applyCleanup)
        else setRetention(historyCount,historyDays,audioCount,audioDays,count,days,applyCleanup)
    }

    /** Apply all pending limits before pruning. A new, less strict audio or
     * photo limit must take effect before any change to the text limit. */
    fun setRetention(text:Int,textAge:Int,audio:Int,audioAge:Int,images:Int,imageAge:Int,cleanup:Boolean) {
        historyCount=text;historyDays=textAge;audioCount=audio;audioDays=audioAge;imageCount=images;imageDays=imageAge
        prefs.edit {
            putInt("historyCount",text);putInt("historyDays",textAge)
            putInt("audioCount",audio);putInt("audioDays",audioAge)
            putInt("imageCount",images);putInt("imageDays",imageAge)
        }
        if(cleanup) {
            val before=history
            pruneHistory()
            if(history != before)saveHistory()
        }
    }
    fun chooseLanguage(id:String,from:Boolean) {
        if(busy || recording || (mode!="text" && from && id=="auto"))return
        if(mode=="camera")stopLiveCamera()
        if(from && id=="auto") { if(source!="auto")manualSource=source;source=id }
        else if(from) { if(id==target)target=if(source=="auto")manualSource else source;source=id;manualSource=id }
        else { if(id==currentSource) { source=target;manualSource=source };target=id }
        saveLanguages()
    }
    fun swap() { if(busy || recording)return;if(dialog!=null)changeTwoWay(false);if(mode=="camera")stopLiveCamera();val old=if(mode!="text")cameraSource else if(source=="auto")detectedSource ?: manualSource else source;source=target;manualSource=source;target=old;saveLanguages() }
    private fun saveLanguages() {
        retry=null;importedAudioRetry=null;detectedSources.clear()
        // A ready multilingual recognizer takes its input language at decode time.
        // Re-evaluate the translation route without tearing down that recognizer.
        if (mode == "voice" && recognitionReady && canRecord(cameraSource)) {
            recognitionPreparation.cancelDeferred()
            // Don't re-arm startup loading after a swap if the translator is already ready.
            if (!onlineVoice && !modelReady) automaticLoadAttempted = false
        } else {
            invalidateRecognition()
        }
        missingVoice=null;missingPackage=null;stopPlayback();translatedAudio.clear();audioRevision++
        prefs.edit().putString("source",source).putString("target",target).putString("manualSource",manualSource).apply()
        if(mode=="camera" && image!=null && !busy) {
            cameraNotice=null;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]=""
            if(sharedPhotoEntry) resetSharedPhotoConfirmation() else recognizeImage()
        }
    }
    fun clear() { if(busy)cancel();stopPlayback();input="";output="";error=null;missingVoice=null;missingPackage=null;timings.remove(mode);firstToken=null;translatedAudio.remove(mode);audioRevision++;if(mode=="voice") { originalAudio=null };if(mode=="camera") { image=null;ocrBlocks=emptyList();translatedBlocks=emptyList() } }
    fun clearOutput() {
        if (busy && timingWorkspace == mode) cancel() else stopPlayback()
        output=""
        timings.remove(mode)
        firstToken=null
        translatedAudio.remove(mode)
        audioRevision++
    }
    fun reportError(message:String) { error=message }
    private fun ui(block:()->Unit) { main.post { if(!closed.get())block() } }
    private fun showFailure(error:Exception) {
        if(error is MissingVoiceException) { missingVoice=error.request;this.error=null }
        else if(error is MissingPackageException) { missingPackage=MissingPackage(error.message.orEmpty(),error.ids,mode);this.error=null }
        else this.error=error.message ?: text("Ошибка обработки","Processing failed")
    }
    private fun checkCancelled() { check(!cancelled.get() && !closed.get()) { text("Отменено","Cancelled") } }
    private fun work(initial:String,timedWorkspace:String?=null,continueTiming:Boolean=false,keepPreparedRecognition:Boolean=false,
                     deferTimingReset:Boolean=false,acceptTiming:()->Boolean={true},block:()->Unit) {
        if(busy || recording)return
        calibrationCancelled.set(true)
        busy=true;error=null;missingVoice=null;missingPackage=null;status=initial;segmentCount=0;segmentIndex=0;cancelled.set(false)
        val previous=if(continueTiming && timedWorkspace!=null)timings[timedWorkspace] ?: ProcessingTiming() else ProcessingTiming()
        if(timedWorkspace!=null && !continueTiming && !deferTimingReset) { timings.remove(timedWorkspace);firstTokens.remove(timedWorkspace) }
        // Own the workspace from submission through the last queued UI update.
        timingWorkspace=timedWorkspace
        worker.execute {
            activeTiming=if(timedWorkspace!=null)ProcessingTimer(previous) else null
            try { checkCancelled();block() } catch(e:Exception) { ui { if(!cancelled.get())showFailure(e) } }
            finally {
                val snapshot=activeTiming?.snapshot()
                if(snapshot!=null && timedWorkspace!=null && acceptTiming())ui {
                    if (!cancelled.get()) timings[timedWorkspace]=snapshot
                }
                activeTiming=null
                if(memorySaving)releaseTranslation()
                if(!retainMediaModels()) {
                    media.releaseSpeech()
                    if(!keepPreparedRecognition || !recognitionReady)releaseRecognition()
                }
                ui {
                    timingWorkspace=null;translatingDraft=false;busy=false;chatBusy=false;streamingOutput=false;onlineTextPreview=null;offlineTextPreview=null;preparingModel=false;verificationProgress=null
                    if(cancelled.get())status=text("Отменено","Cancelled")
                    if(recognitionPreparation.consumeDeferred(recognitionKey()) && inForeground && mode=="voice" && automaticLoad && !memorySaving && !cancelled.get())requestWarmup()
                } } }
    }
    private fun descriptor():JSONObject {
        val rows=JSONObject(getApplication<Application>().assets.open("models.json").bufferedReader().use { it.readText() }).getJSONArray("models")
        return (0 until rows.length()).map { rows.getJSONObject(it) }.first { it.getString("symbol")=="indexTranslation" }
    }
    private fun verify(file:File) {
        val spec=descriptor()
        if(file.length()!=spec.getLong("byteCount"))throw MissingPackageException(text("Установите Index в разделе «Модели».","Install Index in Models."),listOf(PackageCatalog.INDEX_ID))
        val stamp="${file.length()}:${file.lastModified()}:${spec.getString("sha256")}"
        if(file==modelFile && prefs.getString("verifiedModel",null)==stamp)return
        ui { verificationProgress=0f };var received=0L;var previousPercent=-1
        val hash=MessageDigest.getInstance("SHA-256");val buffer=ByteArray(1024*1024)
        file.inputStream().use { stream -> while(true) { checkCancelled();val n=stream.read(buffer);if(n<0)break;hash.update(buffer,0,n);received+=n;val percent=(received*100/file.length()).toInt();if(percent!=previousPercent) { previousPercent=percent;val progress=received.toFloat()/file.length();ui { verificationProgress=progress } } } }
        check(hash.digest().joinToString("") { "%02x".format(it) }==spec.getString("sha256")) { text("Проверка Index не пройдена. Установите модель заново.","Index verification failed. Reinstall the model.") }
        if(file==modelFile)prefs.edit().putString("verifiedModel",stamp).apply()
    }
    private fun releaseTranslation() {
        translationResources.close();engineModel=null
        ui { ready=false }
    }
    private fun ensureVox(): VoxEngine {
        vox?.let { return it }
        releaseTranslation();checkCancelled()
        val path=requirePackagePath(PackageCatalog.VOX_ID,packages.installedPath(PackageCatalog.VOX_ID)) { "VoxNexus" }
        val lease=packages.acquire(PackageCatalog.VOX_ID)
        try {
            val model=measure(ProcessingStage.MODEL_LOAD) { VoxEngine(path.path) }
            if(cancelled.get() || closed.get()) { model.close();checkCancelled() }
            vox=model;voxLease=lease;voxLoadCount++
            prefs.edit().remove("unfinishedAutomaticModelLoad").apply()
            ui { ready=true;preparingModel=false }
            return model
        } catch(e:Throwable) { lease.close(); throw e }
    }

    private fun translateVox(original:String,from:String,to:String,progress:((String)->Unit)?,reportFirstToken:Boolean=true,provisional:Boolean=false):String {
        val runtime=ensureVox()
        val source=if(from=="auto")detectLanguage(original) ?: throw ChooseDirection() else from
        if(source==to)return original
        val started=System.nanoTime()
        val result=StringBuilder()
        val whole=original.trim()
        fun translatePiece(raw:String) {
            checkCancelled()
            val part=if(raw===original)whole else raw.trim()
            if(part.isEmpty())return
            val offset=(System.nanoTime()-started)/1e9
            val completeInput=part==whole
            val prepared=VoxSpokenClock.prepare(part,source,to,allowUnpunctuatedEnd=completeInput)
            val input=VoxDecimalInput.prepare(prepared,source,to,completeInput=completeInput)
            val separator=if(result.isEmpty())"" else if('\n' in raw.takeWhile { it.isWhitespace() })"\n" else " "
            val answer=if(provisional && progress!=null) {
                val committed=result.toString()+separator
                runtime.translateProvisional(input,source,to) { prefix ->
                    if(cancelled.get() || closed.get())false else {progress(committed+prefix);true}
                }
            } else runtime.translate(input,source,to)
            checkCancelled()
            if(answer==null) {
                if(provisional)progress?.invoke(result.toString())
                val (left,right)=TextSegments.bisect(raw)
                translatePiece(left);translatePiece(right)
                return
            }
            if(result.isEmpty()) { if(reportFirstToken)publishFirstToken(offset+answer.firstSeconds) }
            else result.append(separator)
            val restored = VoxVietnameseStreet.restore(answer.text, part, source, to, completeInput = completeInput)
            val scaled = VoxChineseScale.restore(restored, part, source, to, completeInput = completeInput)
            result.append(VoxExactCount.restore(scaled, part, source, to, completeInput = completeInput))
            progress?.invoke(result.toString())
        }
        measure(ProcessingStage.TRANSLATION) { translatePiece(original) }
        return result.toString()
    }
    private fun ensureEngine(model:String=effectiveModel):IndexEngine {
        translationResources.useIndex()
        engine?.let { if(engineModel==model)return it;translationResources.useVox();ui { ready=false } }
        ui { preparingModel=true;status=text("Проверка модели…","Checking model…") }
        require(model=="index")
        val path = modelFile
        if (packages.installedPath(PackageCatalog.INDEX_ID) == null) verify(path)
        checkCancelled()
        ui { verificationProgress=null;status=text("Загрузка модели…","Loading model…") }
        val lease = packages.installedPath(PackageCatalog.INDEX_ID)?.let { packages.acquire(PackageCatalog.INDEX_ID) }
        val loaded = translationResources.openIndex(lease, {
            measure(ProcessingStage.MODEL_LOAD) { IndexEngine.open(path.path,gpu=true,flash=true,mtp=mtp) }
        }, ::checkCancelled)
        engineModel=model;prefs.edit().remove("unfinishedAutomaticModelLoad").apply();ui { ready=true;preparingModel=false };return loaded
    }
    fun prepare() {
        val voice=mode=="voice"
        if(!inForeground || busy || recording || ((modelReady || voice && onlineVoice) && (!voice || recognitionReady)) || !packages.restored.value)return
        automaticLoadAttempted=true;preparingModel=true
        val requestedKey=recognitionKey();val from=cameraSource
        val ticket=if(voice)recognitionPreparation.begin(requestedKey) else null
        recognitionRevision++
        work(text("Загрузка модели…","Loading model…"),keepPreparedRecognition=voice) {
            val start=System.nanoTime()
            try {
                val model=effectiveModel
                if(voice && onlineVoice) {
                    releaseTranslation()
                } else {
                    if (!TranslationLanguages.canUseOffline(pairSource, target))
                        error(text("Для этой пары доступен только онлайн-перевод через ChatGPT."))
                    if(!modelInstalled(model))throw MissingPackageException(text("Установите выбранную модель в разделе «Модели» или выберите другую.","Install the selected model in Models or choose another one."),
                        listOfNotNull(translationPackageFor(model)))
                    when {
                        voice && memorySaving -> releaseTranslation()
                        model=="vox" -> ensureVox()
                        else -> ensureEngine(model)
                    }
                }
                if(voice) {
                    checkCancelled()
                    try {
                        prepareRecognition(from);checkCancelled()
                        if(mode!="voice" || recognitionKey()!=requestedKey || !recognitionPreparation.complete(requireNotNull(ticket))) {
                            releaseRecognition()
                        } else ui { recognitionRevision++ }
                    } catch(e:Exception) { releaseRecognition();throw e }
                }
            } finally {
                val duration=(System.nanoTime()-start)/1e9;ui { preparationSeconds=duration }
                prefs.edit().remove("unfinishedAutomaticModelLoad").apply()
            }
        }
    }
    private fun translateParts(text:String,language:String,from:String=currentSource,progress:((String)->Unit)?=null,reportFirstToken:Boolean=true,provisional:Boolean=false):String {
        if (!TranslationLanguages.canUseOffline(from, language))
            error(text("Для этой пары доступен только онлайн-перевод через ChatGPT."))
        val model=resolveModel(from,language) ?: run {
            if(from=="auto") error(text("Не удалось определить язык текста. Добавьте больше текста или выберите исходный язык вручную."))
            throw MissingPackageException(text("Установите Index в разделе «Модели».","Install Index in Models."),listOf(PackageCatalog.INDEX_ID))
        }
        if(model=="vox")return translateVox(text,from,language,progress,reportFirstToken,provisional)
        val runtime=ensureEngine(model);checkCancelled();ui { status=this.text("Подготовка текста…","Preparing text…") }
        // The narrow quality profile applies only to the whole logical input.
        // Count the actual prepared content (including constraints) for the reserve.
        val preflight=runtime.preflight()
        var whole=IndexRequest.qualityCandidate(text,from,language,prefs.getBoolean("indexConditionalQuality",true))?.takeIf {
            checkCancelled();preflight.fits(it)
        }
        val parts=(if(whole!=null)listOf(text) else TextSegments.splitForTranslation(text) { part ->
            checkCancelled();preflight.fits(IndexRequest(part,language))
        }).toMutableList()
        val initialCount=parts.size
        ui { segmentCount=initialCount;segmentIndex=0 }
        val result=StringBuilder();val start=System.nanoTime()
        var index=0
        var pendingNewlines=0
        while(index<parts.size) {
            checkCancelled()
            val part=parts[index]
            val currentIndex=index+1;val currentCount=parts.size
            ui { segmentIndex=currentIndex;status=text("Перевожу","Translating")+(if(currentCount>1)" · $currentIndex/$currentCount" else "") }
            if(part.isBlank()) {
                pendingNewlines+=(part.count{it=='\n'}).coerceAtMost(2)
                pendingNewlines=pendingNewlines.coerceAtMost(2)
                index++
                continue
            }
            val separator=if(result.isEmpty())"" else if(pendingNewlines>=2)"\n\n" else if(pendingNewlines==1 || part.startsWith("\n"))"\n" else " "
            val committed=result.toString()
            val poller=progress?.let { publish -> PartialPoller(main,{ runtime.partial() }) { if(it.isNotBlank())publish(committed+separator+it) } }
            val translated=try { preflight.translate(whole ?: IndexRequest(part,language)) } finally { poller?.stop() }
            when(translated) {
                is TranslationResult.Success -> {
                    if(result.isEmpty() && reportFirstToken)publishFirstToken(translated.firstTokenSeconds)
                    result.append(separator);result.append(translated.text);progress?.invoke(result.toString())
                    pendingNewlines=0;index++
                }
                TranslationResult.Cancelled -> error(text("Отменено","Cancelled"))
                TranslationResult.Limit -> {
                    // Same non-truncating retry as Apple: discard the uncommitted
                    // prefix, split the original chunk and retry without whole-input constraints.
                    checkCancelled();whole=null;progress?.invoke(committed)
                    val (left,right)=TextSegments.bisect(part)
                    parts[index]=left;parts.add(index+1,right)
                    val revisedCount=parts.size
                    ui { segmentCount=revisedCount }
                }
                else -> error(text("Не удалось выполнить перевод.","Translation failed."))
            }
        }
        addTiming(ProcessingStage.TRANSLATION,(System.nanoTime()-start)/1e9);return result.toString()
    }
    fun translate() = translateInput(null)
    private fun translateInput(forced:String?) {
        if(input.isBlank() || busy || recording)return
        val original=input;val workspace=mode
        val paired=dialog.takeIf { forced==null && workspace=="text" }
        val from=forced ?: currentSource
        val to=if(forced!=null) dialog?.other(forced) ?: return else target
        val version=planRevision
        onlineTextPreview=null;offlineTextPreview=null
        retry=null;directions.remove(workspace);detectedSource=null
        reviewOutput.remove(workspace);outputs[workspace]="";translatedAudio.remove(workspace);audioRevision++;timings.remove(mode);firstToken=null
        translatingDraft=workspace=="text"
        work(text("Подготовка перевода…","Preparing translation…"),workspace) {
            try {
                val answer=if(workspace=="text")try {
                    planResult(original,null,from,to,paired,fastOnlineText) { partial ->
                        ui {
                            if(!cancelled.get() && planRevision==version && inputs[workspace]==original)
                                onlineTextPreview=partial
                        }
                    }
                } finally { ui { onlineTextPreview=null } } else null
                val source=answer?.source ?: paired?.detect(original,::detectLanguage) ?: if(paired==null)from else throw ChooseDirection()
                val destination=paired?.from(source)?.second ?: to
                finishTranslation(original,source,destination,workspace,answer?.translations?.single())
            } catch(e:ChooseDirection) {
                if(paired==null)throw e
                ui { if(!cancelled.get() && inputs[workspace]==original)retry=Retry(workspace,paired,false,version) }
            }
        }
    }
    private fun finishTranslation(original:String,from:String,language:String,workspace:String,preparedTranslation:String?=null,speak:Boolean=automaticSpeech) {
        val resolved=if(from=="auto")detectLanguage(original) else from
        val source = resolved ?: from
        val longPreview=workspace=="text" && preparedTranslation==null && LocalTextPreviewPolicy.accepts(original)
        val sourceParagraphs=if(workspace=="text" && preparedTranslation==null)ParagraphTranslation.of(original) else null
        // Keep Index's existing automatic source fallback if the system detector is uncertain.
        ui { if(from=="auto" && !cancelled.get())detectedSource=resolved }
        val retain=retainMediaModels()
        if(!retain) { releaseRecognition();media.releaseSpeech() }
        val preload=if(speak && retain)preloadVoice(language) else null
        // Finished sentences are spoken while Index writes the rest (Piper family and Supertonic; OmniVoice
        // and Wayu are too large to run beside Index). Synthesis runs on the voice thread after the preload.
        val localVox = preparedTranslation == null && resolveModel(source,language) == "vox"
        val checks = if(localVox) VoxTranslationReview(original,source,language) else null
        val travel = checks?.travel == true
        // Keep the transcript and history verbatim. Check the final text before handing it to TTS.
        val request = if(travel && sourceParagraphs!=null) sourceParagraphs.join(sourceParagraphs.parts.map { VoxTravel.prepare(it,source,language,false) })
            else if(travel) VoxTravel.prepare(original,source,language,workspace=="voice") else original
        val paragraphs=if(sourceParagraphs!=null) ParagraphTranslation.of(request) else null
        val feed=if(speak && !longPreview && paragraphs==null && checks?.needsFinalText != true && preparedTranslation==null && !memorySaving && streamableVoice(language))SentenceFeed() else null
        val streamKey="$workspace:target:streaming"
        val speechJob=feed?.let { sentences -> voiceLoader.submit(java.util.concurrent.Callable { synthesizeAndPlay(sentences.sentences(),language,streamKey,false,startSeconds=2) }) }
        val stream:(String)->Unit={ partial ->
            if(!longPreview)feed?.offer(partial)
            ui { if(!cancelled.get()) {
                if(longPreview) {
                    if(inputs[workspace]==original)offlineTextPreview=partial.takeIf { it.isNotEmpty() }
                } else { outputs[workspace]=partial;streamingOutput=true }
            } }
        }
        val raw=try { TranslationRouting.translate(original,source,language) {
            preparedTranslation ?: if(paragraphs==null) translateParts(request,language,source,if(travel && !longPreview) null else stream,provisional=longPreview) else {
                // Inference sees the whole input, including antecedents. Restore
                // formatting before publishing any text or handing it to speech.
                val whole = translateParts(request,language,source,if(longPreview)stream else null,provisional=longPreview)
                checkCancelled()
                val restored = paragraphs.contextual(whole,source,language) ?: run {
                    val anchors = paragraphs.anchors(::checkCancelled) { part ->
                        translateParts(part,language,source,null,reportFirstToken=false).also { check(it.isNotBlank());checkCancelled() }
                    }
                    paragraphs.align(whole,anchors,source,language) ?: paragraphs.join(anchors)
                }
                if(!travel || longPreview) stream(restored)
                restored
            }
        } }
            catch(e:Exception) { feed?.abort();if(feed!=null)ui { stopPlayback() };ui { if(streamingOutput)outputs[workspace]="";streamingOutput=false;offlineTextPreview=null };throw e }
            finally { if(feed==null)preload?.get() }
        val checked=checks?.finish(request,raw)
        val translated=checked?.text ?: raw
        val review=checked?.checkAmounts == true
        if(cancelled.get())feed?.abort() else feed?.finish(translated)
        checkCancelled()
        ui { if(!cancelled.get()) {
            if(review) reviewOutput[workspace]=translated else reviewOutput.remove(workspace)
            offlineTextPreview=null
            if(workspace!="text")inputs[workspace]=original
            outputs[workspace]=translated;status=text("Готово","Done")
            rememberDirection(workspace,resolved ?: from,language)
        } }
        // Commit the completed translation before optional speech, as on iOS.
        val historyId=archive(original,translated,resolved ?: from,language,workspace,null)
        var speech:SpeechAudio?=null
        if(speak && !review) {
            val finalKey="$workspace:target:${translated.hashCode()}"
            try {
                speech=if(speechJob!=null) {
                    ui { if(playbackKey==streamKey)playbackKey=finalKey }
                    try { speechJob.get().also { ui { if(playbackKey==streamKey)playbackKey=finalKey } } }
                    catch(e:java.util.concurrent.ExecutionException) { throw (e.cause as? Exception) ?: e }
                } else synthesizeAndPlay(translated,language,finalKey)
                checkCancelled();val completed=checkNotNull(speech);ui { if(!cancelled.get()) { translatedAudio[workspace]=completed;audioRevision++ } }
            }
            catch(e:Exception) { ui { if(!cancelled.get())showFailure(e) } }
        }
        checkCancelled()
        if(recordAudio)speech?.let { if(historyId==null || !appendHistorySpeech(historyId,it))archive(original,translated,resolved ?: from,language,workspace,it) }
    }
    private fun detectLanguage(text:String):String?=try {
        val manager=getApplication<Application>().getSystemService(android.view.textclassifier.TextClassificationManager::class.java)
        val result=manager.textClassifier.detectLanguage(android.view.textclassifier.TextLanguage.Request.Builder(text.take(10000)).build())
        if(result.localeHypothesisCount>0 && result.getConfidenceScore(result.getLocale(0))>=.5f)result.getLocale(0).language.takeIf { it in IndexLanguages.byId } else null
    } catch(_:Exception) { null }
    fun cancel() { onlineTextPreview=null;offlineTextPreview=null;recognitionPreparation.cancelDeferred();if(busy) { stopPlayback();cancelled.set(true);chat.cancel();status=text("Отменяю…","Cancelling…");systemSpeech.cancel();mlKitOcr.cancel();engine?.cancel();vox?.cancel();media.cancel() } }
    private fun releaseRecognition(invalidate:Boolean=true) {
        if(invalidate)recognitionPreparation.invalidate(clearDeferred=false)
        media.releaseRecognition();systemSpeech.releasePrepared()
        ui { recognitionRevision++ }
    }
    private fun invalidateRecognition() {
        automaticLoadAttempted=false
        recognitionPreparation.invalidate();recognitionRevision++
        media.cancel();systemSpeech.cancel()
        worker.execute { releaseRecognition(invalidate=false) }
    }
    private val pendingResourceRelease=java.util.concurrent.atomic.AtomicInteger(0)
    private fun releaseRuntimeCaches(translation:Boolean) {
        if(closed.get())return
        recognitionPreparation.invalidate();recognitionRevision++
        if(translation)ready=false
        val flags=if(translation)3 else 1
        if(pendingResourceRelease.getAndUpdate { it or flags }!=0)return
        worker.execute {
            while(true) {
                val next=pendingResourceRelease.getAndSet(0)
                if(next==0)break
                if(next and 2!=0)releaseTranslation()
                releaseRecognition(invalidate=false);media.releaseSpeech()
            }
        }
    }
    fun unload() { if(!busy)releaseRuntimeCaches(translation=true) }
    fun trimMemory(releaseTranslation:Boolean=false) {
        if(closed.get())return
        // Do not immediately reload under pressure. A fresh foreground or changed
        // route may warm again; a user request can always load compatible assets.
        automaticPreparationAttemptKey=preparationKey;automaticLoadAttempted=true
        releaseRuntimeCaches(releaseTranslation)
    }
    private fun memoryInfo()=ActivityManager.MemoryInfo().also {
        getApplication<Application>().getSystemService(ActivityManager::class.java).getMemoryInfo(it)
    }
    private fun retainMediaModels(info:ActivityManager.MemoryInfo=memoryInfo()) =
        MediaCachePolicy.retain(info.totalMem,info.availMem,info.threshold,memorySaving || info.lowMemory)
    // Android 14+ no longer delivers RUNNING_LOW/onLowMemory; also sample idle headroom.
    private val memoryTicker=object:Runnable { override fun run() {
        if(closed.get())return
        if(!busy && !recording && !previewProcessing) {
            val info=memoryInfo()
            val pressure=info.lowMemory || info.availMem<info.threshold*2
            if(pressure || (!retainMediaModels(info) && !recognitionReady))trimMemory(releaseTranslation=pressure)
        }
        main.postDelayed(this,15_000)
    } }
    fun foreground() {
        if(!inForeground) { inForeground=true;requestWarmup() }
        main.removeCallbacks(memoryTicker);main.postDelayed(memoryTicker,15_000)
    }
    /** Finish releasing native mappings first, then start the FGS on main only while the
     * originating screen is still visible. Leaving the app cancels this handoff. */
    private fun packageAction(visible:()->Boolean,automatic:Boolean=false,onCancelled:()->Unit={},launch:()->Unit) {
        if(busy || recording)return
        calibrationCancelled.set(true)
        busy=true;cancelled.set(false);error=null;status=text("Подготовка моделей…","Preparing models…")
        worker.execute {
            try {
                releaseTranslation();releaseRecognition();media.releaseSpeech()
                ui {
                    automaticLoadAttempted=false
                    busy=false
                    if(cancelled.get() || !visible()) {
                        if(cancelled.get() && inForeground)onCancelled()
                        if(!automatic)error=text("Вернитесь в приложение и повторите действие.","Return to the app and try again.")
                    } else {
                        try { launch() } catch(e:Exception) { error=PackageMessages.display(e.message, uiLanguage) ?: text("Не удалось запустить загрузку.","Could not start the download.") }
                    }
                }
            } catch(e:Exception) { ui { busy=false;error=e.message } }
        }
    }
    private var approvedResumeAttempt:String?=null
    internal fun hasApprovedResumableDownloads()=packages.approvedResumableIds().isNotEmpty()
    internal fun tryResumeApprovedDownloads() {
        if(!inForeground || busy || recording || probing || calibrating || chatBusy || !packages.restored.value)return
        val network=DownloadAccess.snapshot(getApplication<Application>())
        val ids=packages.approvedResumableIds(network.state)
        if(ids.isEmpty())return
        val key="$preparationGeneration|${network.state}|${network.handle}|${ids.joinToString(",")}"
        if(approvedResumeAttempt==key)return
        approvedResumeAttempt=key
        packageAction({inForeground},automatic=true,onCancelled={ids.forEach(packages::revokeResume)}) {
            PackageDownloads.resumeApproved(getApplication(),ids,network)
        }
    }
    internal fun startPackages(ids: List<String>, approved: DownloadNetwork?, visible: () -> Boolean, afterStart: () -> Unit) {
        packageAction(visible) {
            PackageDownloads.startAll(getApplication(), ids, approved)
            afterStart()
        }
    }
    fun startPackage(id:String,visible:()->Boolean) {
        packageAction(visible) { PackageDownloads.start(getApplication(),id) }
    }
    fun importPackage(id:String,uri:Uri,visible:()->Boolean) {
        packageAction(visible) { PackageDownloads.importFile(getApplication(),id,uri) }
    }
    fun removePackage(id:String) { if(busy || recording)return;worker.execute { releaseTranslation();releaseRecognition();media.releaseSpeech();packages.remove(id) } }
    // The catalog is immutable. Installation and preference changes are checked on each lookup.
    internal val voicesByLanguage by lazy {
        packages.catalog.filter { it.category==PackageCategory.VOICE }
            .flatMap { pack -> pack.languages.map { it to pack } }.groupBy({ it.first }, { it.second })
    }
    fun selectedVoice(language:String):String? {
        audioRevision
        val installed=packages.states.value
        return PackageVoiceDefaults.resolve(voicesByLanguage[language].orEmpty(), language,
            prefs.getString("voice.$language",null)) { installed[it.id]?.phase == PackagePhase.INSTALLED }?.id
    }
    fun selectVoice(language:String,id:String) { if(selectedVoice(language)!=id)worker.execute { media.releaseSpeech() };missingVoice=null;stopPlayback();translatedAudio.clear();prefs.edit().putString("voice.$language",id).apply();audioRevision++ }
    fun selectedRecognition():String? { audioRevision;return prefs.getString("recognitionModel",null) }
    fun selectRecognition(id:String) { calibrationCancelled.set(true);if(prefs.getString("recognitionModel",null)!=id)invalidateRecognition();recognitionPreference="automatic";prefs.edit().putString("recognitionPreference","automatic").putString("recognitionModel",id).apply();audioRevision++ }
    private fun installedPackage(category:PackageCategory,language:String,preferred:String?=null):Pair<OfflinePackage,File> {
        val candidates=packages.catalog.filter { it.category==category && (category!=PackageCategory.RECOGNITION || recognitionPreference!="whisper" || it.backend=="whisper") && it.unavailableReason==null && it.backend!="ocr-detector" && (language=="auto" || it.supports(language) || it.languages.isEmpty()) && !(it.backend in setOf("omnilingual",FluidExperimentPackage.BACKEND) && language=="auto") }
        val selected=if(preferred!=null)candidates.firstOrNull { it.id==preferred }
            else if(category==PackageCategory.RECOGNITION)candidates.firstOrNull { it.backend=="whisper" } ?: candidates.firstOrNull()
            else candidates.firstOrNull()
        val message=text("Установите выбранную модель в разделе «Модели» или выберите другую.","Install the selected model in Models or choose another one.")
        if(selected==null)error(message)
        return selected to requirePackagePath(selected.id,packages.installedPath(selected.id)) { message }
    }
    private fun findFile(root:File,predicate:(File)->Boolean):File=root.walkTopDown().firstOrNull { it.isFile && predicate(it) } ?: error(text("В пакете отсутствует нужный файл.","Required file is missing from the package."))
    private fun piperFiles(root: File, mms: Boolean) =
        PiperVoiceFiles.resolve(root, mms, ::bundledEspeak)
            ?: error(text("В пакете отсутствует нужный файл.","Required file is missing from the package."))
    private fun preloadVoice(language:String):java.util.concurrent.Future<*> {
        val selected=selectedVoice(language)
        val pack=packages.catalog.firstOrNull { it.id==selected && it.category==PackageCategory.VOICE && it.supports(language) && it.unavailableReason==null && it.backend in setOf("piper","vits","mms","supertonic") }
        val path=pack?.let { packages.installedPath(it.id) }
        return voiceLoader.submit {
            try {
                if(pack!=null && path!=null && !cancelled.get() && !closed.get())packages.acquire(pack.id).use {
                    if(pack.backend=="supertonic") {
                        val config=findFile(path) { it.name=="tts.json" }
                        if(!cancelled.get() && !closed.get())media.preloadSupertonic(config.parent!!)
                        return@use
                    }
                    val files = piperFiles(path, pack.backend == "mms")
                    if(!cancelled.get() && !closed.get())media.preloadPiper(files.model.path,files.tokens.path,files.data)
                }
            } catch(_:Exception) { /* The ordinary synthesis path reports an unavailable voice. */ }
        }
    }
    private fun streamableVoice(language:String):Boolean {
        val selected=selectedVoice(language)
        return packages.catalog.any { it.id==selected && it.category==PackageCategory.VOICE && it.supports(language) && it.unavailableReason==null && it.backend in setOf("piper","vits","mms","supertonic") }
    }
    private fun synthesizeAndPlay(text:String,language:String,key:String,retain:Boolean=true):SpeechAudio? {
        val id = selectedVoice(language)
        val split = if(speed <= 1.25f && packages.catalog.any { it.id == id && it.backend == "supertonic" })
            SentenceFeed.openingSentences(text, language) else null
        return if(split == null) synthesizeAndPlay(sequenceOf(text),language,key,true,retain=retain)
            else synthesizeAndPlay(split.asSequence(),language,key,true,startSeconds=2,retain=retain)
    }
    /** [texts] may block until the next translated sentence exists; all pieces form one utterance. */
    private fun synthesizeAndPlay(texts:Sequence<String>,language:String,key:String,showStatus:Boolean,startSeconds:Int=4,retain:Boolean=true):SpeechAudio? {
        val epoch=playbackEpoch.get()
        var stream:SpeechStream?=null // Accessed only by FIFO main-thread posts.
        val opening=SpeechStartBuffer(startSeconds)
        ui { if(playbackEpoch.get()==epoch)clearPlayback() }
        fun enqueue(chunk:SpeechAudio) {
            ui {
                if(!cancelled.get() && playbackEpoch.get()==epoch)try {
                    if(stream==null) {
                        stream=player.startStream(chunk.sampleRate,speed);playbackKey=key;playing=true;playbackPaused=false;main.post(playbackTicker)
                    }
                    stream?.offer(chunk)
                } catch(e:Exception) { stopPlayback();error=e.message }
            }
        }
        return try {
            val audio=measure(ProcessingStage.SYNTHESIS) { synthesizeImpl(texts,language,showStatus,retain) { chunk ->
                opening.accept(chunk).forEach(::enqueue)
            } }
            checkCancelled();opening.finish().forEach(::enqueue)
            ui { if(playbackEpoch.get()==epoch)stream?.finish() }
            audio
        } catch(e:Exception) {
            ui { if(playbackEpoch.get()==epoch)stopPlayback() };throw e
        }
    }
    private fun synthesizeImpl(texts:Sequence<String>,language:String,showStatus:Boolean,retain:Boolean,onChunk:(SpeechAudio)->Unit):SpeechAudio? {
        checkCancelled()
        val selected=selectedVoice(language)
        val pack=packages.catalog.firstOrNull { it.id==selected && it.category==PackageCategory.VOICE && it.supports(language) && it.unavailableReason==null }
            ?: error(this.text("Для выбранного языка нет доступной озвучки. Выберите другой голос в настройках.","No voice is available for this language. Choose another voice in settings."))
        val path=requireVoicePath(pack.id,language,mode,packages.installedPath(pack.id))
        if(showStatus)ui { status=this.text("Подготовка озвучки…","Preparing speech…") }
        if(memorySaving) { releaseTranslation();releaseRecognition() }
        checkCancelled()
        return packages.acquire(pack.id).use {
            val normalizer=StreamingSpeechLoudness()
            val capture=SpeechCapture(retain)
            var firstChunk = true
            fun deliver(raw:SpeechAudio) {
                checkCancelled()
                val pcm = if(firstChunk && pack.backend == "supertonic") SpeechLoudness.trimLeadingSilence(raw) else raw
                firstChunk = false
                normalizer.accept(pcm)?.let { capture.accept(it);onChunk(it) }
            }
            // Keep a live translation lazy. Only split text the translation path has released.
            val speechParts = if (pack.backend == "supertonic" && speed <= 1.25f)
                texts.flatMap { SentenceFeed.supertonicParts(it, language, opening = firstChunk) }.map { it.trim() }.filter { it.isNotEmpty() }
            else texts
            // Resolve paths and parse the voice vocabulary once, inside this package lease.
            val piper by lazy(LazyThreadSafetyMode.NONE) { piperFiles(path, pack.backend == "mms") }
            val mms by lazy(LazyThreadSafetyMode.NONE) {
                MmsSpeechText.Utterance(piper.tokens.readText(), pack.runtimeLanguage(language))
            }
            val supertonic by lazy(LazyThreadSafetyMode.NONE) { findFile(path) { it.name=="tts.json" }.parent!! }
            val pieces = speechParts.flatMap { part ->
                checkCancelled()
                speechPieces(part, language, pack.backend) { if (pack.backend == "mms") mms.prepare(it) else it }
            }
            for(spoken in pieces) {
                checkCancelled()
                if(pack.backend in setOf("omnivoice","wayu","makham"))media.releaseSpeech()
                when(pack.backend) {
                    "omnivoice" -> deliver(media.synthesizeOmniVoice(path.path,spoken,pack.runtimeLanguage(language)))
                    "wayu" -> deliver(media.synthesizeWayu(WayuAssets.prepare(getApplication()),path.path,spoken,wayuVoice))
                    "makham" -> deliver(media.synthesizeMakham(WayuAssets.prepare(getApplication()),path.path,spoken))
                    "supertonic" -> deliver(media.synthesizeSupertonic(supertonic,spoken,pack.runtimeLanguage(language)))
                    else -> {
                        // The final native aggregate is validated, never enqueued a second time.
                        media.synthesizePiper(piper.model.path,piper.tokens.path,piper.data,spoken) { samples,rate -> deliver(SpeechAudio(samples,rate)) }
                    }
                }
            }
            normalizer.finish()?.let { capture.accept(it);onChunk(it) }
            checkCancelled()
            capture.finish()
        }
    }
    private fun bundledEspeak():File {
        val target=File(getApplication<Application>().noBackupFilesDir,"espeak-ng-data")
        if(File(target,".complete").isFile)return target
        val assets=getApplication<Application>().assets
        fun copyAsset(path:String,file:File) {
            checkCancelled();val children=assets.list(path).orEmpty()
            if(children.isEmpty()) { file.parentFile?.mkdirs();assets.open(path).use { input -> file.outputStream().use { input.copyTo(it) } } }
            else { file.mkdirs();children.forEach { copyAsset("$path/$it",File(file,it)) } }
        }
        copyAsset("espeak-ng-data",target);File(target,".complete").writeText("1");return target
    }

    fun isTextPlaying(original:Boolean=false):Boolean {
        val key=if(original && mode=="voice")"voice.recording"
            else "$mode:${if(original)"source" else "target"}:${(if(original)input else output).hashCode()}"
        return playing && playbackKey==key
    }
    fun readText(original:Boolean=false) {
        // Automatic speech may start before the translation worker finishes bookkeeping.
        if(isTextPlaying(original)) { stopPlayback();return }
        if(busy || recording)return
        if(original && mode=="voice") { playOriginal();return }
        val workspace=mode;val content=if(original)input else output
        val language=if(original) { if(resultSource=="auto")detectedSource else resultSource } else resultTarget
        if(content.isBlank())return
        val key="$workspace:${if(original)"source" else "target"}:${content.hashCode()}"
        if(language==null) { error=text("Для озвучки оригинала выберите язык.","Select the source language to read the original.");return }
        if(!original && translatedAudio[workspace]!=null) { playSpeech(translatedAudio.getValue(workspace),key);return }
        work(text("Подготовка озвучки…","Preparing speech…"),workspace,continueTiming=true) {
            val speech=synthesizeAndPlay(content,language,key,retain=!original || recordAudio)
            checkCancelled()
            if(speech==null)return@work
            archiveManualSpeech(content,language,workspace,original,speech)
            ui { if(!cancelled.get() && !original && outputs[workspace]==content) { translatedAudio[workspace]=speech;audioRevision++ } }
        }
    }
    fun playOriginal() {
        if(mode!="voice" || busy || recording)return
        val original=originalAudio ?: return
        if(playing && playbackKey=="voice.recording") { stopPlayback();return }
        playSpeech(original,"voice.recording",normalizeVolume=true)
    }
    private val playbackTicker=object:Runnable { override fun run() {
        if(filePlayer==null && playing && !player.isPlaying) { player.metrics?.failure?.let { error=it };playing=false;playbackPaused=false;return }
        if(filePlayer==null && playing)playbackPaused=player.isPaused
        if(playing)main.postDelayed(this,150)
    } }
    private fun playSpeech(audio:SpeechAudio,key:String?=null,normalizeVolume:Boolean=false) {
        stopPlayback();try { player.play(audio,speed,normalizeVolume);playbackKey=key;playing=true;playbackPaused=false;main.post(playbackTicker) } catch(e:Exception) { error=e.message }
    }
    fun pausePlayback() {
        val file=filePlayer
        if(file!=null) {
            if(playbackPaused)file.start() else file.pause()
            playbackPaused=!playbackPaused
        } else {
            if(player.isPaused)player.resume() else player.pause()
            playbackPaused=player.isPaused
        }
    }
    fun stopPlayback() { playbackEpoch.incrementAndGet();clearPlayback() }
    private fun clearPlayback() { main.removeCallbacks(playbackTicker);player.stop();filePlayer?.release();filePlayer=null;activePreview=null;playingFile=null;playbackKey=null;playing=false;playbackPaused=false }
    fun previewId(pack:OfflinePackage,language:String):String? {
        val id=if(pack.backend=="wayu")"wayu-$wayuVoice" else pack.id+if(pack.backend in setOf("supertonic","omnivoice"))"-$language" else ""
        return id.takeIf { "$it.m4a" in previews }
    }
    fun stopPreview() { if(activePreview!=null)stopPlayback() }
    fun stopHistoryPlayback() { if(filePlayer!=null && activePreview==null)stopPlayback() }
    fun playPreview(id:String) {
        if(activePreview==id) { stopPlayback();return };stopPlayback();activePreview=id
        try {
            val media=android.media.MediaPlayer();filePlayer=media
            getApplication<Application>().assets.openFd("VoicePreviews/$id.m4a").use { media.setDataSource(it.fileDescriptor,it.startOffset,it.length) }
            preparePlayer(media,id)
        } catch(e:Exception) { stopPlayback();error=e.message }
    }
    fun playHistory(name:String) {
        if(playingFile==name) { pausePlayback();return };val file=historyFile(name) ?: return;stopPlayback()
        try { val media=android.media.MediaPlayer();filePlayer=media;media.setDataSource(file.path);preparePlayer(media,name) }
        catch(e:Exception) { stopPlayback();error=e.message }
    }
    private fun preparePlayer(media:android.media.MediaPlayer,id:String) {
        media.setAudioAttributes(android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_MEDIA).setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH).build())
        media.setOnPreparedListener { if(filePlayer===it) { it.playbackParams=android.media.PlaybackParams().setSpeed(speed);it.start();playing=true;playbackPaused=false;playingFile=id } }
        media.setOnCompletionListener { if(filePlayer===it)stopPlayback() };media.setOnErrorListener { failed,_,_ -> if(filePlayer===failed) { stopPlayback();error=text("Не удалось воспроизвести файл.","Could not play the file.") };true };media.prepareAsync()
    }
    private fun prepareExport(extension:String,ready:(File)->Unit,write:(File)->Unit) {
        exports.prune()
        checkCancelled()
        val file=exports.create(extension) { write(it);checkCancelled() }
        if(!main.post {
            if(closed.get() || cancelled.get())file.delete() else ready(file)
        })file.delete()
    }
    fun exportAudio(original:Boolean=false,ready:(File)->Unit) {
        val speech=if(original)originalAudio else translatedAudio[mode];if(speech==null || busy)return
        work(text("Подготовка аудио…","Preparing audio…")) {
            prepareExport("wav",ready) { player.exportWav(it,speech,normalizeVolume=original) }
        }
    }
    private val ticker=object:Runnable { override fun run() {
        if(!recording)return
        val now=System.currentTimeMillis();val interval=if(lastRecordingTick==0L)0L else now-lastRecordingTick;lastRecordingTick=now
        recordingMillis=recorder.elapsedMillis
        if (!recordingPaused) {
            val age = android.os.SystemClock.elapsedRealtime() - recorder.rmsMeasuredAtMillis
            val speech = recorder.speechDetected && recorder.lastSpeechMillis == recordingMillis
            microphoneActivity = microphoneActivity.sample(recorder.rms, speech, age)
        }
        recorder.failure?.let { discardRecording();error=it;return }
        if(!recorder.isRecording) { finishRecording();return }
        if(!recordingPaused) { quietMillis=if(recorder.speechDetected)maxOf(0L,recordingMillis-recorder.lastSpeechMillis) else quietMillis+interval
            if((!activeRecordingHold && quietMillis>=activeRecordingSilence*1000L) || recordingMillis>=activeRecordingLimit*60_000L) { finishRecording();return } }
        if(!recordingPaused)offerRecordingPreview()
        main.postDelayed(this,100)
    } }
    private var recordedPair: DialogPair? = null
    private var recordedVersion = 0
    private var recordedOnline = false
    private fun recognizer(language:String) = recognitionPackageId(language)?.let { id ->
        packages.catalog.firstOrNull { it.id==id && it.supports(language) }
    }
    internal val whisperPair get() = dialog?.takeIf { pair ->
        val pack=recognizer(pair.first)
        pack?.backend=="whisper" && pack.supports(pair.second) &&
            pack.runtimeLanguage(pair.first)!=pack.runtimeLanguage(pair.second)
    }
    internal val manualPair get() = dialog?.takeIf { pair ->
        whisperPair==null && (useSystemRecognition() || recognizer(pair.first)!=null && recognizer(pair.second)!=null)
    }
    val missingRecognition get() = listOfNotNull(recognizer(cameraSource), manualPair?.let { recognizer(it.second) })
        .distinctBy { it.id }.filter { packages.installedPath(it.id)==null }
    fun canRecord(language:String):Boolean {
        if(useSystemRecognition())return true
        val pack=recognizer(language) ?: return false
        return packages.installedPath(pack.id)!=null
    }
    fun beginRecording(reverse:Boolean=false) {
        calibrationCancelled.set(true)
        if(busy || recording || previewProcessing || !voiceCanStart || (reverse && manualPair==null))return
        if(!canRecord(if(reverse)target else currentSource))return
        try { cancelled.set(false);recordingPreview?.cancel();recordingPreview=null;previewMessage=null;stopPlayback();translatedAudio.remove("voice");audioRevision++;inputs["voice"]="";outputs["voice"]="";originalAudio=null;recognitionRouteNotice=null;recognitionBackend=null
            retry=null;importedAudioRetry=null;detectedSource=null
            val previous=directions.remove("voice")?.first
            recordedPair=whisperPair;recordedVersion=planRevision;recordedOnline=onlineVoice
            error=null;quietMillis=0;lastRecordingTick=0;activeRecordingSilence=silenceSeconds;activeRecordingHold=recordingMode=="hold";activeRecordingLimit=recordingMinutes
            activeRecordingSource=if(reverse)target else currentSource
            activeRecordingTarget=if(reverse)currentSource else target
            activeRecordingSpeak=automaticSpeech
            microphoneActivity = MicrophoneActivity.quiet
            recorder.start();recording=true;recordingPaused=false;recordingMillis=0
            if (automaticSpeech && !memorySaving && retainMediaModels() &&
                getApplication<Application>().getSystemService(android.os.PowerManager::class.java).currentThermalStatus<android.os.PowerManager.THERMAL_STATUS_SEVERE) {
                val last=previous
                val likely=if(last!=null && recordedPair?.other(last)!=null)last else activeRecordingTarget
                preloadVoice(likely)
            }
            if(recordingPreprocessing && !recordedOnline && dialog==null) {
                val thermal=getApplication<Application>().getSystemService(android.os.PowerManager::class.java).currentThermalStatus
                // Use the same selected package for live phrases and the complete recording.
                val live=liveRecognition(currentSource)
                val backend=live?.let { id -> packages.catalog.first { it.id==id }.backend }
                val compatible=live!=null
                if(indexModel && installed && !memorySaving && compatible && thermal<android.os.PowerManager.THERMAL_STATUS_SEVERE) {
                    recordingPreview=RecordingPreview(currentSource,target,recordingVerification,automaticSpeech,punctuated=backend!="gigaam",recognizer=live)
                    recordingPreview?.let { session -> worker.execute { warmLiveSession(session) } }
                    previewMessage=text("Законченные фразы обрабатываются заранее. Озвучка — после остановки.","Completed phrases are processed now. Speech starts after recording stops.")
                }
            }
            main.post(ticker)
        } catch(e:Exception) { error=e.message }
    }
    fun pauseRecording() {
        if (!recording) return
        if (recordingPaused) recorder.resume() else recorder.pause()
        microphoneActivity = MicrophoneActivity.quiet
        recordingPaused = !recordingPaused
        lastRecordingTick = 0
    }
    private fun offerRecordingPreview() {
        val session=recordingPreview ?: return
        if(previewProcessing)return
        if(session.cancelled || session.suspended)return
        val thermal=getApplication<Application>().getSystemService(android.os.PowerManager::class.java).currentThermalStatus
        if(thermal>=android.os.PowerManager.THERMAL_STATUS_SEVERE) { session.suspend();previewMessage=text("Предварительная обработка приостановлена: устройство нагрелось.","Preview paused because the device is warm.");return }
        val range=session.next((recordingMillis*16).toInt(),(recorder.lastSpeechMillis*16).toInt())
        if(range==null) {
            if(session.suspended)previewMessage=text("Длинная незаконченная фраза будет обработана после остановки.","The long unfinished phrase will be processed after recording stops.")
            return
        }
        val samples=try { recorder.snapshot(range.first,range.last+1) } catch(_:Exception) { session.suspend();return }
        previewProcessing=true
        worker.execute {
            try {
                checkCancelled();if(session.cancelled || session.suspended)return@execute
                if(memorySaving)releaseTranslation()
                val recognized=transcribe(samples,session.prepared().language ?: session.source,session.recognizer)
                checkCancelled();if(session.cancelled || session.suspended || !session.accepts(recognized.text))return@execute
                val phrase=if(session.punctuated)recognized.text else RecordingPreview.sentence(recognized.text)
                val earlier=session.prepared()
                ui { if(recordingPreview===session && !session.cancelled)inputs["voice"]=listOf(earlier.sourceText,phrase).filter { it.isNotBlank() }.joinToString(" ") }
                // The phrase translation grows after the already committed ones, as in the text workspace.
                val stream:(String)->Unit={ partial -> ui { if(recordingPreview===session && !session.cancelled)outputs["voice"]=listOf(earlier.translation,partial).filter { it.isNotBlank() }.joinToString(" ") } }
                val translated=if(recognized.language==session.target)phrase else translateParts(phrase,session.target,recognized.language,stream)
                checkCancelled()
                if(session.commit(range,phrase,translated,recognized.language)) {
                    val result=session.prepared()
                    ui { if(recordingPreview===session && !session.cancelled) { inputs["voice"]=result.sourceText;outputs["voice"]=result.translation;detectedSource=result.language } }
                } else ui { if(recordingPreview===session && !session.cancelled) { val kept=session.prepared();inputs["voice"]=kept.sourceText;outputs["voice"]=kept.translation } }
            } catch(_:Exception) {
                session.suspend()
                ui { if(recordingPreview===session && !session.cancelled) { val kept=session.prepared();inputs["voice"]=kept.sourceText;outputs["voice"]=kept.translation } }
                ui { if(recordingPreview===session && !session.cancelled)previewMessage=text("Предварительная обработка остановлена. Полная запись будет обработана после остановки.","Preview stopped. The full recording will be processed after you stop.") }
            } finally { session.finishAttempt();ui { previewProcessing=false } }
        }
    }
    fun discardRecording() {
        main.removeCallbacks(ticker);recordingPreview?.cancel();recordingPreview=null;cancelled.set(true)
        systemSpeech.cancel();mlKitOcr.cancel();engine?.cancel();media.cancel();discardRecorderIfStarted();microphoneActivity=MicrophoneActivity.quiet;recording=false;recordingPaused=false;recordingMillis=0;previewMessage=null
        inputs["voice"]="";outputs["voice"]=""
    }
    fun finishRecording() {
        if(!recording)return
        main.removeCallbacks(ticker)
        val speechEnd=(recorder.lastSpeechMillis*16).toInt()
        val samples=recorder.stop();microphoneActivity=MicrophoneActivity.quiet;recording=false;recordingPaused=false
        val session=recordingPreview
        if(samples.size<4000) { session?.cancel();recordingPreview=null;error=text("Запись слишком короткая. Попробуйте ещё раз.","Recording is too short. Try again.");return }
        originalAudio=SpeechAudio(samples,16000);audioRevision++
        val from=activeRecordingSource;val language=activeRecordingTarget;val speak=session?.speak ?: activeRecordingSpeak
        // Same serial worker joins the in-flight preview before reading its committed ledger.
        work(text("Распознаю речь…","Recognizing speech…"),"voice") {
            try {
                if(memorySaving)releaseTranslation()
                val prepared=session?.prepared()
                if(session!=null && !session.verify && prepared!=null && prepared.end>0) {
                    val tail=if(speechEnd<=prepared.end)FloatArray(0) else samples.copyOfRange(prepared.end.coerceAtMost(samples.size),samples.size)
                    val recognized=(if(tail.size>=4000)transcribe(tail,prepared.language ?: from,session.recognizer) else null)
                        ?.let { if(session.punctuated || it.text.isBlank()) it else it.copy(text=RecordingPreview.sentence(it.text)) }
                    checkCancelled()
                    val original=listOf(prepared.sourceText,recognized?.text.orEmpty()).filter { it.isNotBlank() }.joinToString(" ")
                    if(recognized!=null && recognized.text.isNotBlank())ui { inputs["voice"]=original }
                    val tailStream:(String)->Unit={ partial -> ui { if(!cancelled.get()) { outputs["voice"]=listOf(prepared.translation,partial).filter { it.isNotBlank() }.joinToString(" ");streamingOutput=true } } }
                    val tailTranslation=recognized?.text?.takeIf { it.isNotBlank() }?.let { if(recognized.language==language) it else translateParts(it,language,recognized.language,tailStream) }.orEmpty()
                    val translated=listOf(prepared.translation,tailTranslation).filter { it.isNotBlank() }.joinToString(" ")
                    finishTranslation(original,prepared.language ?: from,language,"voice",translated,speak)
                } else {
                    // Verification uses the complete recording and replaces provisional text.
                    // Re-translation is deliberate; no stale neighboring phrase is reused.
                    // Without verification the live recognizer also handles a recording with no finished phrase.
                    processUtterance(samples,from,language,recordedPair,recordedOnline,recordedVersion,speak,session)
                }
            } catch(e:Exception) {
                if(!cancelled.get() && recordAudio)archive("","",from,language,"voice",null)
                throw e
            } finally { ui { if(recordingPreview===session) { recordingPreview=null;previewMessage=null } } }
        }
    }
    fun importAudio(uri:Uri) = importAudio(uri) { selected,abort -> AudioImport.decode(getApplication(),selected,abort) }
    /** Internal decoder seam for deterministic cancellation tests. The public picker always uses AudioImport. */
    internal fun importAudio(uri:Uri,decode:(Uri,()->Boolean)->FloatArray) {
        if(mode!="voice" || busy || recording)return
        stopPlayback()
        val from=currentSource;val language=target;val pair=whisperPair;val version=planRevision
        var committed=false
        work(text("Чтение аудиофайла…","Reading audio file…"),"voice",deferTimingReset=true,acceptTiming={committed}) {
            val samples=decode(uri) { cancelled.get() || closed.get() }
            checkCancelled()
            val recording=SpeechAudio(samples,16000)
            // Commit the decoded source on main before any inference or history access.
            // A bad/cancelled selection keeps the previous text, media and timing; a
            // successfully decoded recording still remains available on later ASR failure.
            committed=try {
                AudioImportCommit.apply({main.post(it)},{cancelled.get() || closed.get()},
                    {mode=="voice" && planRevision==version},android.os.SystemClock::elapsedRealtime) {
                    recognitionRouteNotice=null;recognitionBackend=null
                    originalAudio=recording;inputs["voice"]="";outputs["voice"]="";translatedAudio.remove("voice");audioRevision++
                    retry=null;importedAudioRetry=null;detectedSource=null;directions.remove("voice")
                    timings.remove("voice");firstTokens.remove("voice")
                }
            } catch(_:java.util.concurrent.TimeoutException) {
                error(text("Не удалось открыть аудиофайл. Попробуйте ещё раз.","Could not open the audio file. Try again."))
            }
            if(!committed){checkCancelled();return@work}
            checkCancelled();if(memorySaving)releaseTranslation()
            try {
                processUtterance(samples,from,language,pair,false,version,automaticSpeech,offerImportedRetry=true)
            } catch(e:Exception) {
                if(!cancelled.get() && recordAudio)archiveManualSpeech("",from,"voice",true,recording,normalizeVolume=true)
                throw e
            }
        }
    }
    /** Microphone and file import share recognition. Only a consented, current capture can use the network. */
    private fun processUtterance(samples:FloatArray,from:String,to:String,pair:DialogPair?,online:Boolean,
                                 version:Int,speak:Boolean,preview:RecordingPreview?=null,offerImportedRetry:Boolean=false) {
        val raw = if (pair==null) transcribe(samples,from,preview?.recognizer)
                  else transcribe(samples,"auto",recognitionPackageId(pair.first))
        checkCancelled()
        check(raw.text.isNotBlank()) { text("Речь не распознана.","No speech recognized.") }
        val original=if(preview!=null && !preview.punctuated)RecordingPreview.sentence(raw.text) else raw.text
        val pack=recognizer(from)
        val actual=if(pair==null)from else listOf(pair.first,pair.second).firstOrNull {
            pack?.runtimeLanguage(it)==raw.language || it==raw.language
        }
        if(actual==null && pair!=null) {
            ui {
                if(!cancelled.get() && version==planRevision) {
                    inputs["voice"]=original
                    retry=Retry("voice",pair,online,version)
                }
            }
            return
        }
        val language=actual ?: from
        val destination=pair?.other(language) ?: to
        ui { if(!cancelled.get()) { rememberDirection("voice",language,destination);inputs["voice"]=original } }
        // Gate the actual Fluid result (not the planned engine): a long Auto recording may have used Whisper.
        // Keep the original visible for review, do not silently repeat recognition or discard unknown words.
        if(raw.recognitionRuntime==org.openoffline.translator.inference.FluidSpeechExperiment.runtime && org.openoffline.translator.inference.FluidSpeechExperiment.requiresReview(from,original)) {
            if(org.openoffline.translator.inference.FluidSpeechExperiment.wrongScript(from,original))error(text(
                "Fluid Speech распознал текст не на выбранном языке. Исходный текст сохранён; выберите другой распознаватель и повторите запись.",
                "Fluid Speech returned text inconsistent with the selected script. The original is preserved; choose another recognizer and retry."))
            error(text("Fluid Speech не распознал часть текста (<unk>). Исходный текст сохранён; для повторного распознавания выберите Whisper и снова откройте аудиофайл.",
                "Fluid Speech could not recognize part of the text (<unk>). The original text is preserved; choose Whisper and open the audio file again to retry."))
        }
        val prepared=if(online) {
            check(version==planRevision && onlineVoice && consent.transcript && chatConnected)
            val answer=checkNotNull(planResult(original,null,language,destination))
            check(version==planRevision && onlineVoice && consent.transcript)
            answer.translations.single()
        } else null
        finishTranslation(original,language,destination,"voice",prepared,speak)
        if(offerImportedRetry && pair!=null && !online) {
            val request=ImportedAudioRetry.completed(pair,language,destination,version)
            ui {
                if(!cancelled.get() && mode=="voice" && request?.valid(dialog,directions["voice"],planRevision,originalAudio!=null,outputs["voice"].orEmpty().isNotBlank())==true)
                    importedAudioRetry=request
            }
        }
    }

    /** Explicitly retry the imported audio already available to Playback. Always offline. */
    fun retryImportedAudio() {
        val request=importedAudioRetry ?: return
        if(importedRetrySource!=request.source)return
        val samples=originalAudio?.samples ?: return
        importedAudioRetry=null;retry=null
        stopPlayback()
        inputs["voice"]="";outputs["voice"]="";reviewOutput.remove("voice")
        translatedAudio.remove("voice");audioRevision++;directions.remove("voice");detectedSource=null
        work(text("Распознаю речь…"),"voice") {
            processUtterance(samples,request.source,request.target,null,false,request.version,automaticSpeech)
        }
    }

    fun retryDirection(source:String) {
        val request=retry ?: return
        val destination=pendingPair?.other(source) ?: return
        if(busy || recording)return
        retry=null
        when(mode) {
            "text" -> translateInput(source)
            "camera" -> image?.let { bitmap ->
                work(text("Распознаю текст…"),"camera") { processPhoto(bitmap,source,destination,true) }
            }
            "voice" -> {
                val samples=originalAudio?.samples ?: return
                work(text("Распознаю речь…"),"voice") {
                    processUtterance(samples,source,destination,null,request.online,request.version,automaticSpeech)
                }
            }
        }
    }

    private var warmedEngine:IndexEngine?=null
    /** Runs on the worker while the first phrase is still being spoken: loads the live recognizer and sends one tiny
     * Index request, so neither the first recognizer load nor the slower first GPU prefill delays the first phrase. */
    private fun warmLiveSession(session:RecordingPreview) {
        try {
            if(session.cancelled || session.suspended)return
            prepareRecognition(session.source)
            val model=resolveModel(session.source,session.target)?.takeIf { it in PackageCatalog.INDEX_MODELS } ?: return
            val runtime=ensureEngine(model)
            if(warmedEngine!==runtime && !session.cancelled) { runtime.translate(IndexRequest("Hello.",session.target));warmedEngine=runtime }
        } catch(_:Exception) { /* The phrase path reports real failures. */ }
    }
    private fun recognitionPackageId(from: String) = recognitionPlan().recognitionPackageId(from, mode)
    private fun baselineRecognitionPackageId(from: String, choice: String = setupRecognizer) =
        recognitionPlan().baselineRecognitionPackageId(from, choice)
    private fun tinyDetector() = getApplication<Application>().assets.open(TinySpeechPack.VAD).use { it.readBytes() }
    /** The live path never overrides the model used for import or complete-record verification. */
    private fun liveRecognition(from:String):String?=recognitionPackageId(from)?.takeIf { id ->
        packages.catalog.any { it.id==id && it.category==PackageCategory.RECOGNITION && it.unavailableReason==null &&
            it.supports(from) && (it.backend in setOf("whisper","gigaam","tinyasr") || it.id=="parakeet-v2-en-int8") } && packages.installedPath(id)!=null }
    private fun automaticRecognition(from: String) = if (setupRecognizer in setOf("automatic", "classic", "tinyasr"))
        recognitionPackageId(from) else null
    val automaticRecognitionPackage get()=automaticRecognition(currentSource)?.let { id -> packages.catalog.first { it.id==id } }
    private fun useSystemRecognition()=recognitionPreference=="system"
    private fun requireFluidMemory() {
        val info=ActivityManager.MemoryInfo();getApplication<Application>().getSystemService(ActivityManager::class.java).getMemoryInfo(info)
        // Measured peak standalone RAM is ~1.3 GB. Require headroom for the remaining application.
        require(info.totalMem>=3_000_000_000L && !info.lowMemory &&
            (media.recognitionRuntime==org.openoffline.translator.inference.FluidSpeechExperiment.runtime || info.availMem>=1_500_000_000L)) {
            text("Недостаточно свободной памяти для Fluid Speech. Выберите более компактную модель распознавания.",
                "Not enough available memory for Fluid Speech. Choose a smaller recognition model.")
        }
    }
    private fun prepareRecognition(from:String) {
        val automatic=automaticRecognition(from)
        if(automatic==null && useSystemRecognition()) {
            media.releaseRecognition()
            systemSpeech.prepare(from) { cancelled.get() || closed.get() }
            return
        }
        systemSpeech.releasePrepared()
        val selectedId=recognitionPackageId(from)
        if(automaticRecognitionRequested && selectedId==null)
            error(text("Нет совместимой проверенной модели распознавания. Откройте быструю настройку.","No compatible qualified recognition model. Open Quick Setup."))
        if(selectedId==FluidExperimentPackage.ID)require(from in org.openoffline.translator.inference.FluidSpeechExperiment.languages) {
            text("Fluid Speech требует выбранного вручную поддерживаемого языка. Для автоопределения выберите Whisper.",
                "Fluid Speech requires a manually selected supported language. Choose Whisper for Auto.")
        }
        val (pack,path)=installedPackage(PackageCategory.RECOGNITION,from,selectedId)
        packages.acquire(pack.id).use {
            checkCancelled()
            when(pack.backend) {
                FluidExperimentPackage.BACKEND -> { requireFluidMemory();media.preloadFluidSpeechPro(path.path,from) { cancelled.get() || closed.get() } }
                "tinyasr" -> media.preloadTiny(TinySpeechPack.fromId(pack.id), path.path, ::tinyDetector) { cancelled.get() || closed.get() }
                "gigaam","parakeet" -> media.preloadNemo(path.path,pack.backend=="parakeet") { cancelled.get() || closed.get() }
                "omnilingual" -> media.preloadOmnilingual(findFile(path) { it.extension=="onnx" }.path,findFile(path) { it.name=="tokens.txt" }.path) { cancelled.get() || closed.get() }
                "whisper" -> media.preloadWhisper((if(path.isFile)path else findFile(path) { it.extension=="bin" }).path) { cancelled.get() || closed.get() }
                else -> error("Unsupported recognition backend")
            }
        }
    }
    /** [packageId] pins a recording session; all other paths resolve the same language policy/manual choice. */
    private fun transcribe(samples:FloatArray,from:String,packageId:String?=null):Transcript = measure(ProcessingStage.RECOGNITION) {
        try { transcribeImpl(samples,from,packageId) } finally { if(!retainMediaModels() || (automaticRecognition(from)==null && useSystemRecognition()))releaseRecognition() }
    }
    private fun transcribeImpl(samples:FloatArray,from:String,packageId:String?=null):Transcript {
        checkCancelled();ui { status=text("Распознаю речь…","Recognizing speech…") }
        val automatic=automaticRecognition(from)
        if(packageId==null && automatic==null && useSystemRecognition()) {
            ui { recognitionBackend="android";status=text("Распознаю речь на устройстве…","Recognizing speech on device…") }
            try { return systemSpeech.transcribe(samples,from) { cancelled.get() || closed.get() }
                .also { activeTiming?.recognitionRuntime("android") } }
            catch(e:java.util.concurrent.CancellationException) { throw e }
            catch(e:Exception) {
                checkCancelled()
                throw IllegalStateException(text("Встроенное офлайн-распознавание недоступно для этой записи. Проверьте исходный язык и его пакет в настройках Android или выберите Whisper в настройках приложения.",
                    "On-device recognition is unavailable for this recording. Check the source language and its offline pack in Android settings, or choose Whisper in app settings."),e)
            }
        }
        if(packageId==null && automatic!=null && packages.installedPath(automatic)==null) {
            val title=packages.catalog.first { it.id==automatic }.title
            error(text("Модель распознавания %@ не скачана. Нажмите «Скачать распознавание».", "The %@ recognition model is not downloaded. Tap Download recognition.", (title)))
        }
        val plannedId=packageId ?: recognitionPackageId(from)
        if(packageId==null && automaticRecognitionRequested && plannedId==null)
            error(text("Нет совместимой проверенной модели распознавания. Откройте быструю настройку.","No compatible qualified recognition model. Open Quick Setup."))
        val longFluidAuto=packageId==null && automaticRecognitionRequested && plannedId==FluidExperimentPackage.ID &&
            samples.size>org.openoffline.translator.inference.FluidSpeechExperiment.maxFrames
        val selectedId=if(longFluidAuto) {
            recognitionPlan().fluidFallback(from, longRecording = true)
                ?: error(text("Авто: для записи длиннее 30 секунд скачайте Whisper в разделе «Модели» или выберите другую модель.",
                    "Auto: for recordings longer than 30 seconds, download Whisper in Models or choose a different recognition model."))
        } else plannedId
        if(selectedId==FluidExperimentPackage.ID) {
            require(from in org.openoffline.translator.inference.FluidSpeechExperiment.languages && samples.size<=30*16000) {
                text("Fluid Speech — предварительная версия для выбранного вручную языка и записи до 30 секунд. Для автоопределения или длинной записи выберите Whisper.",
                    "Fluid Speech is a preview: manually select a supported language and use audio up to 30 seconds. Choose Whisper for automatic language detection or longer audio.")
            }
        }
        val (pack,path)=installedPackage(PackageCategory.RECOGNITION,from,selectedId)
        ui {
            recognitionBackend=pack.backend
            recognitionRouteNotice=when {
                longFluidAuto -> (if(pack.backend=="whisper")"Whisper" else pack.title)+text(" · Авто: запись длиннее 30 секунд", " · Auto: recording longer than 30 seconds")
                pack.backend==FluidExperimentPackage.BACKEND -> if(automaticRecognitionRequested) text("Fluid Speech Pro · Авто", "Fluid Speech Pro · Auto") else "Fluid Speech Pro"
                else -> null
            }
        }
        val result=packages.acquire(pack.id).use {
            checkCancelled()
            if (pack.backend == FluidExperimentPackage.BACKEND) requireFluidMemory()
            try {
                media.recognizeInstalled(getApplication(), pack, path, samples, from, whisperDateTimeRepair) {
                    cancelled.get() || closed.get()
                }.also { media.recognitionRuntime?.let { activeTiming?.recognitionRuntime(it) } }
            } finally {
                if (pack.backend in setOf("gigaam", "parakeet") && !retainMediaModels()) releaseRecognition()
            }
        }
        if(pack.backend==FluidExperimentPackage.BACKEND && automaticRecognitionRequested &&
            org.openoffline.translator.inference.FluidSpeechExperiment.requiresReview(from,result.text)) {
            val fallback=recognitionPlan().fluidFallback(from, longRecording = false)
            if(fallback!=null) {
                try {
                    checkCancelled()
                    val recovered=transcribeImpl(samples,from,fallback)
                    if(recovered.text.isNotBlank() && !org.openoffline.translator.inference.FluidSpeechExperiment.requiresReview(from,recovered.text)) {
                        val alternate=packages.catalog.first { it.id==fallback }
                        ui { recognitionRouteNotice=alternate.title+text(" · Авто: Fluid не уверен в распознавании"," · Auto: Fluid recognition uncertain") }
                        return recovered
                    }
                } catch(e:java.util.concurrent.CancellationException) { throw e }
                catch(_:Exception) { checkCancelled() }
                // Failed recovery is not a successful transcript: preserve the Fluid source and warning.
                ui { recognitionBackend=FluidExperimentPackage.BACKEND; recognitionRouteNotice=text("Fluid Speech Pro · Авто","Fluid Speech Pro · Auto") }
            }
        }
        return result
    }
    private val cameraEpoch=java.util.concurrent.atomic.AtomicLong(0)
    @Volatile private var latestCameraSignature:CameraSample?=null
    private var cameraAnchor:CameraSample?=null
    var liveCameraProcessing by mutableStateOf(false);private set
    var liveCameraOverlay by mutableStateOf<Bitmap?>(null);private set
    var liveCameraMessage by mutableStateOf<String?>(null);private set
    private val cameraRefresh=CameraRefresh()
    private var cameraTranslations=CameraTranslation(128)
    private fun cameraRoute(source:String, target:String) =
        CameraTranslation.Route(source, target, resolveModel(source,target), prefs.getBoolean("indexConditionalQuality", true))

    fun stopLiveCamera() {
        cameraEpoch.incrementAndGet();liveCameraOverlay=null;cameraAnchor=null;latestCameraSignature=null
        cameraRefresh.reset();cameraTranslations=CameraTranslation(128);liveCameraMessage=null
        if(liveCameraProcessing) { mlKitOcr.cancel();engine?.cancel();vox?.cancel();media.cancel() }
    }
    fun receiveCameraFrame(frame:org.openoffline.translator.android.camera.CameraFrame,isCurrent:()->Boolean) {
        if(planEnabled || closed.get() || mode!="camera" || image!=null || busy || recording || !isCurrent()) { frame.close();return }
        val signature=frame.sample;latestCameraSignature=signature
        if(cameraAnchor?.moved(signature)==true) {
            cameraRefresh.reset()
            cameraEpoch.incrementAndGet();liveCameraOverlay=null;cameraAnchor=signature
            if(liveCameraProcessing) { mlKitOcr.cancel();engine?.cancel();vox?.cancel();media.cancel() }
        }
        if(liveCameraProcessing || cameraRefresh.maySkip(signature,android.os.SystemClock.elapsedRealtime())) {
            frame.close();return
        }
        val memo=cameraTranslations
        cameraAnchor=signature;val epoch=cameraEpoch.get();val from=cameraSource;val fixedTarget=target;val pair=dialog
        liveCameraProcessing=true;liveCameraMessage=text("Распознаю текст…","Recognizing text…");cancelled.set(false)
        worker.execute {
            try {
                if(epoch!=cameraEpoch.get() || !isCurrent())return@execute
                checkCancelled();if(memorySaving)releaseTranslation()
                val width=frame.bitmap.width;val height=frame.bitmap.height
                val (resolved,blocks)=try { readPhoto(frame.bitmap,from,pair) { epoch!=cameraEpoch.get() || !isCurrent() || closed.get() || cancelled.get() } } finally { frame.close() }
                val language=pair?.other(resolved) ?: fixedTarget
                fun current()=epoch==cameraEpoch.get() && isCurrent() && !closed.get() && !cancelled.get()
                if(!current())return@execute
                if(blocks.isEmpty()) { ui { if(current()) {
                    cameraRefresh.completed(signature,android.os.SystemClock.elapsedRealtime())
                    liveCameraOverlay=null;liveCameraMessage=text("Наведите камеру на текст","Point the camera at text") } };return@execute }
                ui { if(current())liveCameraMessage=text("Перевожу надписи…","Translating text…") }
                val route=cameraRoute(resolved,language)
                val lines=memo.translate(blocks.map { it.text },route,{ check(current()) }) {
                    translateParts(it,language,resolved)
                }
                check(current())
                val warning=lines.any { it.checkAmounts }
                val overlay=renderLiveOverlay(width,height,blocks,lines.map { it.text })
                ui {
                    val latest=latestCameraSignature
                    if(current() && latest!=null && !signature.moved(latest)) {
                        cameraRefresh.completed(signature,android.os.SystemClock.elapsedRealtime())
                        liveCameraOverlay=overlay
                        liveCameraMessage=if(warning)text("Сверьте с оригиналом сумму, валюту, вес или время.")
                            else text("Перевод обновляется при изменении текста","Translation updates when text changes")
                    } else overlay.recycle()
                }
            } catch(e:Exception) {
                ui { if(epoch==cameraEpoch.get() && isCurrent()) {
                    liveCameraOverlay=null
                    liveCameraMessage=if(e is ChooseDirection)text("Выберите язык текста на изображении.","Select the language of the image text.")
                        else e.message ?: text("Не удалось распознать текст.","Text recognition failed.")
                } }
            } finally { frame.close();if(memorySaving)releaseTranslation();ui { liveCameraProcessing=false } }
        }
    }
    fun acceptCameraPhoto(bitmap:Bitmap) {
        imageRevision=planRevision
        stopLiveCamera();cameraNotice=null;image=bitmap;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]=""
        recognizeImage()
    }
    fun resumeCamera() { retry=null;stopLiveCamera();cameraNotice=null;image=null;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]="";error=null }
    fun rectifyImage(corners:FloatArray) {
        val original=image ?: return
        work(text("Исправляю перспективу…","Correcting perspective…")) {
            val rectified=org.openoffline.translator.android.camera.ImagePerspective.rectify(original,corners)
            checkCancelled();ui { image=rectified;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]="" }
        }
    }
    private fun recognizeBlocks(bitmap:Bitmap,from:String,isCancelled:()->Boolean={cancelled.get() || closed.get()}):List<OcrBlock> {
        check(from!="auto") { text("Выберите язык текста на изображении.","Select the language of the image text.") }
        val script=OcrRouting.mlKitScript(from)
        ui { cameraNotice=if(script!=null)text("OCR: Google ML Kit · на устройстве", "OCR: Google ML Kit · on device") else text("OCR: PP-OCR · на устройстве", "OCR: PP-OCR · on device") }
        return if(script!=null)mlKitOcr.recognize(bitmap,script,isCancelled) else recognizeOpenBlocks(bitmap,from)
    }
    // Two immutable bundled dictionaries. The serial OCR worker never caches package paths or leases.
    private val cameraDictionaries=mutableMapOf<String,List<String>>()
    private fun recognizeOpenBlocks(bitmap:Bitmap,from:String):List<OcrBlock> {
        val detectorId=if(packages.installedPath("ppocr-v5-mobile-det")!=null)"ppocr-v5-mobile-det" else "ppocr-v5-det"
        val detector=requirePackagePath(OCR_DETECTOR_DOWNLOAD,packages.installedPath(detectorId)) {
            text("Установите модель поиска текста OCR в разделе «Модели».","Install the OCR text detector in Models.")
        }
        val pack=installedPackage(PackageCategory.OCR,from).first
        return packages.acquire(detectorId).use {
            packages.acquire(pack.id).use {
                val path=packages.installedPath(pack.id) ?: error(text("OCR-пакет недоступен.","OCR package unavailable."))
                val name=if(pack.id.contains("eslav"))"ocr-eslav-characters.json" else "ocr-english-characters.json"
                val dictionary=cameraDictionaries.getOrPut(name) {
                    val chars=JSONArray(getApplication<Application>().assets.open(name).bufferedReader().use { it.readText() })
                    List(chars.length()) { chars.getString(it) }
                }
                media.recognize(bitmap,detector.path,path.path,dictionary)
            }
        }
    }
    // A Share action opens a local preview only. Neither OCR nor a remote
    // request is authorized until the user presses Translate in Kat.
    internal fun openSharedImage(uri:Uri) {
        if(busy || recording || sharedPhotoEntry)return
        sharedPhotoEntry=true
        sharedPhotoPending=true
        previousMode=mode
        mode="camera"
        imageRevision=-1
        stopLiveCamera()
        work(text("Открываю изображение…","Opening image…"),"camera") {
            val decoded = try { decodeIncomingImage(getApplication<Application>(),uri,::checkCancelled) }
                catch(_:Exception) { throw java.io.IOException(text("Не удалось открыть изображение. Выберите другое фото.")) }
            try { checkCancelled() } catch(e:Exception) { decoded.recycle();throw e }
            ui {
                if(cancelled.get())decoded.recycle()
                else { cameraNotice=null;image=decoded;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]="" }
            }
        }
    }

    private fun resetSharedPhotoConfirmation() {
        sharedPhotoPending=true;imageRevision=-1;cameraNotice=null;ocrBlocks=emptyList();translatedBlocks=emptyList()
        inputs["camera"]="";outputs["camera"]="";reviewOutput.remove("camera")
    }

    internal fun confirmSharedPhoto() {
        if(!sharedPhotoEntry || image==null || busy || recording)return
        sharedPhotoPending=false
        imageRevision=planRevision
        recognizeImage()
    }

    fun loadImage(uri:Uri) {
        if(busy || recording)return
        stopLiveCamera()
        work(text("Открываю изображение…","Opening image…"),"camera") {
            // Leave the current photo and its translation intact until the new source opens.
            val bitmap = try {
                val source = ImageDecoder.createSource(getApplication<Application>().contentResolver, uri)
                ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val scale = minOf(1f, 2048f / maxOf(info.size.width, info.size.height))
                    decoder.setTargetSize((info.size.width * scale).toInt().coerceAtLeast(1),
                        (info.size.height * scale).toInt().coerceAtLeast(1))
                }
            } catch (e: Exception) {
                if (e !is java.io.IOException && e !is SecurityException && e !is IllegalArgumentException) throw e
                throw java.io.IOException(text("Не удалось открыть изображение. Выберите другое фото."), e)
            }
            checkCancelled();imageRevision=planRevision;ui { cameraNotice=null;image=bitmap;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]="" }
            processPhoto(bitmap,cameraSource,target)
        }
    }
    fun cropImage(left:Float,top:Float,right:Float,bottom:Float) {
        val current=image ?: return
        val x=(left.coerceIn(0f,.95f)*current.width).toInt();val y=(top.coerceIn(0f,.95f)*current.height).toInt()
        val w=((right.coerceIn(left+.01f,1f)*current.width).toInt()-x).coerceIn(1,current.width-x)
        val h=((bottom.coerceIn(top+.01f,1f)*current.height).toInt()-y).coerceIn(1,current.height-y)
        image=Bitmap.createBitmap(current,x,y,w,h);ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]=""
    }
    fun recognizeImage() {
        if(sharedPhotoEntry && sharedPhotoPending)return
        cameraNotice=null
        val bitmap=image ?: return;val from=cameraSource;val language=target
        work(text("Распознаю текст…","Recognizing text…"),"camera") { processPhoto(bitmap,from,language) }
    }
    private fun readPhoto(bitmap:Bitmap,from:String,pair:DialogPair?,cancel:()->Boolean):Pair<String,List<OcrBlock>> {
        if(pair==null)return from to recognizeBlocks(bitmap,from,cancel)
        var missing:MissingPackageException?=null
        val options=listOf(pair.first,pair.second).distinctBy { OcrRouting.mlKitScript(it)?.name ?: it }
        var foundText=false
        val candidates=options.mapNotNull { code ->
            if(cancel())throw java.util.concurrent.CancellationException()
            val blocks=try { recognizeBlocks(bitmap,code,cancel) }
                catch(e:MissingPackageException) { missing=e;return@mapNotNull null }
            if(blocks.none { it.text.isNotBlank() })return@mapNotNull null
            foundText=true
            val joined=blocks.joinToString(" ") { it.text }
            val detected=pair.detect(joined,::detectLanguage) ?: return@mapNotNull null
            if(options.size>1 && detected!=code)return@mapNotNull null
            detected to blocks
        }
        if(candidates.isEmpty())missing?.let { throw it }
        // Only offer direction choices for actual text, never for a blank viewfinder.
        if(!foundText)return from to emptyList()
        return candidates.singleOrNull() ?: throw ChooseDirection()
    }
    private fun processPhoto(bitmap:Bitmap,from:String,language:String,fixed:Boolean=false) {
        if(planEnabled && imageRevision!=planRevision)throw IllegalStateException(text("Сделайте или выберите снимок для отправки в ChatGPT."))
        val pair=if(fixed)null else dialog
        val version=planRevision
        ui { retry=null }
        try {
            val answer=planResult(null,bitmap,from,language,pair)
            val (detected,blocks)=if(answer!=null)answer.source to answer.blocks else {
                if(memorySaving)releaseTranslation()
                measure(ProcessingStage.RECOGNITION) { readPhoto(bitmap,from,pair) { cancelled.get() || closed.get() } }
            }
            checkCancelled()
            check(blocks.isNotEmpty()) { text("Текст не найден. Измените область или язык.","No text found. Change the crop or source language.") }
            val destination=pair?.from(detected)?.second ?: language
            val original=blocks.joinToString("\n") { it.text }
            ui { if(!cancelled.get() && image===bitmap) { ocrBlocks=blocks;inputs["camera"]=original } }
            val localVox=answer==null && resolveModel(detected,destination)=="vox"
            var review=false
            val translated=answer?.translations ?: CameraTranslation().translate(
                blocks.map { it.text },cameraRoute(detected,destination),::checkCancelled
            ) { translateParts(it,destination,detected) }.map {
                if(it.checkAmounts)review=true
                it.text
            }
            checkCancelled()
            val result=translated.joinToString("\n")
            if(localVox && (VoxCurrencyAssociation.mismatch(original,result) ||
                    VoxNumericReview.expected(original,detected,destination)?.mismatch(result)==true))review=true
            ui { if(!cancelled.get()) {
                rememberDirection("camera",detected,destination)
                if(review) reviewOutput["camera"]=result else reviewOutput.remove("camera")
                translatedBlocks=translated;outputs["camera"]=result
                if(answer!=null)cameraNotice="ChatGPT"
            } }
            archive(original,result,detected,destination,"camera",null) { renderPhoto(bitmap,blocks,translated) }
        } catch(e:ChooseDirection) {
            if(pair==null)throw e
            ui { if(!cancelled.get() && image===bitmap) {
                ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]=""
                retry=Retry("camera",pair,false,version)
            } }
        }
    }
    fun rotateImage() {
        val original=image ?: return;val transform=android.graphics.Matrix().apply { postRotate(90f) }
        image=Bitmap.createBitmap(original,0,0,original.width,original.height,transform,true);ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]=""
    }
    fun exportPicture(ready:(File)->Unit) {
        val bitmap=image ?: return;val blocks=ocrBlocks;val texts=translatedBlocks
        work(text("Подготовка изображения…","Preparing image…")) {
            prepareExport("png",ready) { file ->
                val rendered=renderPhoto(bitmap,blocks,texts)
                try { file.outputStream().use { out -> check(rendered.compress(Bitmap.CompressFormat.PNG,100,out)) } }
                finally { rendered.recycle() }
            }
        }
    }
    fun saveCameraToGallery() {
        val bitmap=image ?: return;val blocks=ocrBlocks;val texts=translatedBlocks
        cameraNotice=null
        work(text("Сохранение…","Saving…")) {
            val resolver=getApplication<Application>().contentResolver
            val values=android.content.ContentValues().apply {
                put(android.provider.MediaStore.Images.Media.DISPLAY_NAME,"Kat-${System.currentTimeMillis()}.png")
                put(android.provider.MediaStore.Images.Media.MIME_TYPE,"image/png")
                put(android.provider.MediaStore.Images.Media.RELATIVE_PATH,"Pictures/Kat translator")
                put(android.provider.MediaStore.Images.Media.IS_PENDING,1)
            }
            val uri=resolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,values) ?: error(text("Не удалось сохранить изображение.","Could not save image."))
            try {
                checkCancelled()
                val rendered=renderPhoto(bitmap,blocks,texts)
                try {
                    checkNotNull(resolver.openOutputStream(uri,"w")).use { output ->
                        check(rendered.compress(Bitmap.CompressFormat.PNG,100,output))
                    }
                } finally { rendered.recycle() }
                checkCancelled()
                values.clear()
                values.put(android.provider.MediaStore.Images.Media.IS_PENDING,0)
                check(resolver.update(uri,values,null,null)>0) {
                    text("Не удалось сохранить изображение.","Could not save image.")
                }
                ui { cameraNotice=text("Изображение сохранено в галерею","Image saved to gallery");status=cameraNotice!! }
            } catch(e:Throwable) {
                runCatching { resolver.delete(uri,null,null) }
                throw e
            }
        }
    }
    fun clearCameraText() { stopLiveCamera();cameraNotice=null;ocrBlocks=emptyList();translatedBlocks=emptyList();inputs["camera"]="";outputs["camera"]="" }
    fun saveExport(file:File,uri:Uri) {
        work(text("Сохранение…","Saving…")) { getApplication<Application>().contentResolver.openOutputStream(uri,"wt")!!.use { out -> file.inputStream().use { it.copyTo(out) } };ui { status=text("Сохранено","Saved") } }
    }
    fun exportImage():File? {
        val bitmap=image ?: return null
        val rendered=renderPhoto(bitmap,ocrBlocks,translatedBlocks)
        return try { exports.create("png") { it.outputStream().use { out -> check(rendered.compress(Bitmap.CompressFormat.PNG,100,out)) } } }
        finally { rendered.recycle() }
    }
    // The live viewfinder keeps its single-pass renderer.
    private fun renderLiveOverlay(w:Int,h:Int,blocks:List<OcrBlock>,translations:List<String>):Bitmap {
        val rendered=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);val canvas=android.graphics.Canvas(rendered);val paint=android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        blocks.zip(translations).forEach { (block,text) ->
            val left=block.left*w;val top=block.top*h;val width=((block.right-block.left)*w).toInt().coerceAtLeast(40)
            val textPaint=android.text.TextPaint(paint).apply { color=android.graphics.Color.BLACK;textSize=maxOf(12f,(block.bottom-block.top)*h*.7f) }
            val layout=android.text.StaticLayout.Builder.obtain(text,0,text.length,textPaint,width).build()
            paint.color=android.graphics.Color.WHITE;canvas.drawRect(left,top,left+width,top+maxOf(layout.height.toFloat(),(block.bottom-block.top)*h),paint)
            canvas.save();canvas.translate(left,top);layout.draw(canvas);canvas.restore()
        };return rendered
    }
    private fun publishHistory(entry:TranslationEntry, keepAfterSpeechCancel:Boolean=false) {
        // Always dispose of uncommitted attachments, including during activity teardown.
        if(!main.post {
            if(closed.get() || (!keepAfterSpeechCancel && cancelled.get()))deleteFiles(entry)
            else { history=listOf(entry)+history;pruneHistory();saveHistory() }
        })deleteFiles(entry)
    }

    private fun archiveManualSpeech(content:String,language:String,workspace:String,original:Boolean,speech:SpeechAudio,normalizeVolume:Boolean=false) {
        if(!recordAudio)return
        if(!original)historyTargets[workspace]?.let { (id,text,target) ->
            if(content==text && language==target && history.any { it.id==id } && appendHistorySpeech(id,speech))return
        }
        val id=UUID.randomUUID().toString()
        val name=historyMedia.writeAudio(if(original)"$id-original.wav" else "$id.wav",
            { player.exportWav(it,speech,normalizeVolume) },::checkCancelled)
        publishHistory(TranslationEntry(id,if(original && recordHistory)content else "",
            if(!original && recordHistory)content else "",language,System.currentTimeMillis(),language,workspace,
            if(original)null else name,null,if(original)name else null))
    }

    private fun appendHistorySpeech(id:String,speech:SpeechAudio):Boolean {
        if(!recordAudio)return false
        val name=historyMedia.writeAudio("$id.wav",{ player.exportWav(it,speech) },::checkCancelled)
        main.post {
            val row=history.firstOrNull { it.id==id }
            if(row==null || (closed.get() && row.audio!=name))historyMedia.file(name)?.delete()
            else if(!closed.get()) {
                history=history.map { if(it.id==id)it.copy(audio=name) else it }
                pruneHistory()
                saveHistory()
            }
        }
        return true
    }

    private fun archive(original:String,translated:String,from:String,target:String,kind:String,speech:SpeechAudio?,picture:(()->Bitmap)?=null):String? {
        val recording=originalAudio.takeIf { recordAudio && kind=="voice" }
        val saveSpeech=recordAudio && speech!=null
        if(!recordHistory && !saveSpeech && recording==null && !(recordImages && picture!=null))return null
        checkCancelled()
        val id=UUID.randomUUID().toString()
        var audioPath:String?=null
        var imagePath:String?=null
        var originalPath:String?=null
        var published=false
        try {
            if(saveSpeech)audioPath=historyMedia.writeAudio("$id.wav",{ player.exportWav(it,checkNotNull(speech)) },::checkCancelled)
            if(recording!=null)originalPath=historyMedia.writeAudio("$id-original.wav",{
                player.exportWav(it,recording,normalizeVolume=true)
            },::checkCancelled)
            imagePath=writePhotoArchive(recordImages,picture) { File(archiveDir,"$id.png") }
            checkCancelled()
            val entry=TranslationEntry(id,if(recordHistory)original else "",if(recordHistory)translated else "",
                target,System.currentTimeMillis(),from,kind,audioPath,imagePath,originalPath)
            // Cancelling subsequent speech must not discard the completed translation.
            publishHistory(entry,keepAfterSpeechCancel=true)
            published=true
            if(translated.isNotBlank())historyTargets[kind]=Triple(id,translated,target)
            return id
        } finally {
            if(!published)listOfNotNull(audioPath,originalPath,imagePath).forEach { historyMedia.file(it)?.delete() }
        }
    }
    fun historyFile(name:String?):File?=historyMedia.file(name)
    // Reference only a completed result that still matches this editor. An edit clears its direction.
    internal fun currentTextEntryId(): String? {
        if (!recordHistory || mode != "text" || output.isBlank()) return null
        val id = historyTargets["text"]?.first ?: return null
        return history.firstOrNull {
            it.id == id && it.kind == "text" && it.original == input && it.translated == output &&
                directions["text"] == (it.source to it.target)
        }?.id
    }

    internal fun restoreTextEntry(id: String?, review: Boolean) {
        if (id == null || !recordHistory || mode != "text") return
        val entry = history.firstOrNull {
            it.id == id && it.kind == "text" && it.original.isNotBlank() && it.translated.isNotBlank()
        } ?: return
        // Unlike opening a history row, returning to a task must not change the selected pair.
        input = entry.original
        output = entry.translated
        rememberDirection("text", entry.source, entry.target)
        historyTargets["text"] = Triple(id, entry.translated, entry.target)
        if (review) reviewOutput["text"] = entry.translated
    }

    fun openHistory(entry:TranslationEntry) {
        if(busy || recording)return
        mode=if(entry.kind=="camera")"text" else entry.kind;input=entry.original;output=entry.translated;target=entry.target;source=entry.source;saveLanguages()
        if(mode=="voice") {
            originalAudio=null;audioRevision++
            historyFile(entry.originalAudio)?.let { file -> work(text("Открываю запись…","Opening recording…")) {
                val samples=AudioImport.decode(getApplication(),Uri.fromFile(file)) { cancelled.get() || closed.get() }
                checkCancelled();ui { originalAudio=SpeechAudio(samples,16000);audioRevision++ }
            } }
        }
    }
    fun deleteHistory(id:String) {
        val removed=history.filter { it.id==id }
        if(removed.isEmpty())return
        if(playingFile!=null && removed.any { playingFile==it.audio || playingFile==it.originalAudio })stopPlayback()
        history=history.filterNot { it.id==id }
        for ((key, value) in historyTargets) if(value.first==id)historyTargets.remove(key,value)
        removed.forEach(::deleteFiles)
        saveHistory()
    }
    fun clearHistory() { stopHistoryPlayback();history.forEach(::deleteFiles);historyTargets.clear();history=emptyList();saveHistory() }
    private fun deleteFiles(entry:TranslationEntry) { listOf(entry.audio,entry.image,entry.originalAudio).forEach { historyFile(it)?.delete() } }
    private fun restoreHistory() {
        try {
            val rows=JSONArray(prefs.getString("history","[]"))
            val ids=hashSetOf<String>()
            val restored=(0 until rows.length()).mapNotNull { i ->
                val row=rows.optJSONObject(i) ?: return@mapNotNull null
                fun field(name:String, fallback:String="") = row.opt(name) as? String ?: fallback
                val incoming=field("id")
                // A duplicate must not crash the keyed history list or claim the same attachment.
                val id=if(incoming.isNotBlank() && ids.add(incoming))incoming else UUID.randomUUID().toString()
                val audio=historyMedia.attachment(id,field("audio"),".wav")
                val clip=field("originalAudio")
                val originalAudio=historyMedia.attachment(id,clip,"-original.wav")
                    ?: if(audio==null)historyMedia.attachment(id,clip,".wav") else null
                val kind=field("kind").takeIf { it=="voice" || it=="camera" } ?: "text"
                TranslationEntry(id,field("original"),field("translated"),field("target",target),
                    row.optLong("time",System.currentTimeMillis()),field("source","auto"),kind,audio,
                    historyMedia.attachment(id,field("image"),".png"),originalAudio)
            }
            history=restored
            pruneHistory()
            // Expiration during restore must be permanent, not just a filtered view.
            // Avoid writing the archive on unchanged startups or after an unreadable JSON.
            if(history != restored) saveHistory()
        } catch(_:Exception) {
            error=text("Не удалось прочитать историю переводов","Could not read translation history")
        }
    }
    private fun pruneHistory() {
        var textCount=0;var pictures=0;val now=System.currentTimeMillis()
        val keptAudio=org.openoffline.translator.android.history.AudioHistoryRetention.select(history.map { org.openoffline.translator.android.history.AudioRetentionEntry(it.id,it.time,it.audio,it.originalAudio) },audioCount,audioDays,now)
        if(playingFile!=null && playingFile !in keptAudio && history.any { playingFile==it.audio || playingFile==it.originalAudio })
            stopHistoryPlayback()
        history=history.mapNotNull { original ->
            var row=original
            fun expired(days:Int)=days>0 && row.time<now-days*86_400_000L
            if(row.original.isNotEmpty() || row.translated.isNotEmpty()) {
                if(expired(historyDays) || (historyCount>0 && textCount>=historyCount))row=row.copy(original="",translated="")
                else textCount++
            }
            if(row.audio!=null && row.audio !in keptAudio) { historyFile(row.audio)?.delete();row=row.copy(audio=null) }
            if(row.originalAudio!=null && row.originalAudio !in keptAudio) { historyFile(row.originalAudio)?.delete();row=row.copy(originalAudio=null) }
            if(row.image!=null) {
                if(expired(imageDays) || (imageCount>0 && pictures>=imageCount)) {
                    historyFile(row.image)?.delete();row=row.copy(image=null)
                } else pictures++
            }
            if(row.original.isEmpty() && row.translated.isEmpty() && row.audio==null && row.image==null && row.originalAudio==null)null else row
        }
    }
    private fun saveHistory() { val rows=JSONArray();history.forEach { rows.put(JSONObject().put("id",it.id).put("original",it.original).put("translated",it.translated).put("target",it.target).put("time",it.time).put("source",it.source).put("kind",it.kind).put("audio",it.audio ?: "").put("image",it.image ?: "").put("originalAudio",it.originalAudio ?: "")) };prefs.edit().putString("history",rows.toString()).apply() }
    val translationRuntimeLabel get()=(if(translationModel==AUTO_TRANSLATION)"Авто · " else "")+when(effectiveModel) { "vox" -> "VoxNexus · 0.6B · Q4_0";else -> "Index-Translate 9B · Q4_K_M · Vulkan" }
    fun diagnostics():String {
        val info=ActivityManager.MemoryInfo();(getApplication<Application>().getSystemService(Application.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
        return "Kat translator Android\n${translationRuntimeLabel}\nMTP: $mtpActive\nPackage check: ${packages.restorationSeconds} s (${packages.startupCachedPackages} cached, ${packages.startupFullVerifications} full checks)\nPreparation: ${preparationSeconds ?: "—"} s\nWorkspace: $mode\nRecognition: ${timing?.recognition ?: "—"} s\nTranslation: ${seconds ?: "—"} s\nSpeech synthesis: ${timing?.synthesis ?: "—"} s\nModel load: ${timing?.modelLoad ?: "—"} s\nTotal processing (excludes recording/playback): ${timing?.total ?: "—"} s\nFirst token: ${firstToken ?: "—"} s\nRAM free: ${info.availMem/1024/1024} MiB / ${info.totalMem/1024/1024} MiB\nStorage free: ${archiveDir.usableSpace/1024/1024} MiB\nAndroid: ${android.os.Build.VERSION.RELEASE}\nDevice: ${android.os.Build.MODEL}"
    }
    fun background() {
        calibrationCancelled.set(true);probeCancelled.set(true);calibrationPending.clear()
        inForeground=false
        main.removeCallbacks(memoryTicker)
        stopLiveCamera()
        if(recording)discardRecording()
        recordingPreview?.suspend()
        if(previewProcessing) { engine?.cancel();media.cancel() }
        // Opening the system browser temporarily backgrounds this activity.
        if(!chatBusy)cancel()
        stopPlayback()
        trimMemory(releaseTranslation=true)
    }
    override fun onCleared() { closed.set(true);cancelled.set(true);chat.cancel();systemSpeech.close();mlKitOcr.close();recordingPreview?.cancel();main.removeCallbacks(ticker);main.removeCallbacks(playbackTicker);main.removeCallbacks(memoryTicker);discardRecorderIfStarted();player.stop();filePlayer?.release();engine?.cancel();vox?.cancel();media.cancel();worker.execute { releaseTranslation();media.close() };worker.shutdown();voiceLoader.shutdownNow() }
}

internal fun initialSetupLanguage(saved: String?, vararg locales: java.util.Locale): String {
    if (saved != null && saved in TranslationLanguages.byId) return saved
    for (locale in locales) {
        // The catalog uses no/tl. Some Android releases also return legacy Java identifiers.
        val code = when (val language = locale.language) {
            "nb" -> "no"
            "fil" -> "tl"
            "iw" -> "he"
            "in" -> "id"
            "ji" -> "yi"
            else -> language
        }
        val variant = code + "-" + locale.script
        if (variant in IndexLanguages.byId) return variant
        if (code in IndexLanguages.byId) return code
    }
    return "en"
}

internal fun readLanguageSetup(prefs: android.content.SharedPreferences): PackageLanguageSetup {
    val locales = android.os.LocaleList.getDefault()
    val primary = initialSetupLanguage(prefs.getString("setup.primary", null), *Array(locales.size()) { locales[it] })
    return PackageLanguageSetup(
        primary,
        prefs.getString("setup.targets", if (primary == "en") "ru" else "en")!!.split(",").filter { it.isNotBlank() },
        prefs.getBoolean("setup.recognition", true),
        prefs.getBoolean("setup.speech", true),
        prefs.getString("setup.extraPrimaries", "")!!.split(",").filter { it.isNotBlank() },
    )
}

internal fun translationPlanIdFor(model: String, strongDevice: Boolean): String =
    if (model != AUTO_TRANSLATION) checkNotNull(translationPackageFor(model))
    else if (strongDevice) PackageLanguageSetup.AUTO_STRONG else PackageLanguageSetup.AUTO_COMPACT

/** The app and keyboard must agree on explicit selections, installed alternatives and measured quality. */
internal class LocalRecognitionPlan(
    private val packages: PackageRepository,
    private val languageSetup: PackageLanguageSetup,
    private val target: String,
    private val totalMemory: Long,
    private val projectionGflops: Float,
    private val memorySaving: Boolean,
    private val translationPlanId: String,
    private val setupRecognizer: String,
    private val whisperDateTimeRepair: Boolean,
    private val calibration: RecognitionCalibration,
) {
    private val automaticRecognitionRequested = setupRecognizer == "automatic"
    private val fluidDeviceEligible = !memorySaving && totalMemory >= 5_500_000_000L

    fun calibrationCandidates(from:String):List<OfflinePackage> {
        val installed=packages.catalog.filter { it.category==PackageCategory.RECOGNITION && it.supports(from) &&
            it.unavailableReason==null && packages.installedPath(it.id)!=null }
        val baseline=baselineRecognitionPackageId(from,"automatic")
        return installed.filter {
            when(it.backend) {
                "tinyasr" -> it.id==baseline || installed.none { other->other.id==baseline && other.backend=="tinyasr" }
                "gigaam" -> from=="ru"
                "parakeet" -> from=="en" && it.id=="parakeet-v2-en-int8"
                "whisper" -> fluidDeviceEligible && it.id==RecognitionRouting.whisperIds.firstOrNull { id->installed.any { model->model.id==id } }
                FluidExperimentPackage.BACKEND -> fluidDeviceEligible && from in RecognitionRouting.fluidAutoLanguages
                else -> false
            }
        }.sortedWith(compareBy<OfflinePackage> { if(it.id==baseline)0 else when(it.backend) {
            "tinyasr"->1;FluidExperimentPackage.BACKEND->2;"gigaam","parakeet"->3;else->4
        }}.thenBy { it.id }).distinctBy { it.backend }.take(4)
    }
    internal fun savedCalibration(from:String):CalibrationResult? {
        if(from !in CalibrationPolicy.languages || !packages.restored.value)return null
        val models=calibrationCandidates(from)
        if(models.size<2)return null
        return calibration.cachedCompatible(from,totalMemory,models,whisperDateTimeRepair)
    }

    fun recognitionPackageId(from: String, mode: String): String? {
        val baseline=baselineRecognitionPackageId(from)
        val fixed=RecognitionRouting.isFixedVoiceRequest(mode,from)
        if(automaticRecognitionRequested && fixed && fluidDeviceEligible) {
            // Separate fixed-direction requests (including two microphone buttons)
            // remain exactly the same when two-way is enabled. Whisper alone may
            // enter the distinct automatic language-detection path.
            savedCalibration(from)?.let { profile ->
                return profile.winner?.takeIf { id -> packages.installedPath(id)!=null &&
                    packages.catalog.any { it.id==id && it.supports(from) && it.unavailableReason==null } }
            }
        }
        return if(RecognitionRouting.fluidAutoCandidate(if(automaticRecognitionRequested)"automatic" else setupRecognizer,from,
                fixed,fluidDeviceEligible,
                packages.restored.value && packages.installedPath(FluidExperimentPackage.ID)!=null,
                baseline,baseline!=null && packages.installedPath(baseline)!=null)) FluidExperimentPackage.ID else baseline
    }
    fun baselineRecognitionPackageId(from: String,choice:String=setupRecognizer): String? {
        val scope = languageSetup.withActivePair(from, target).languages
        val installed = if (from == "en") TinySpeechPack.entries.mapNotNull { pack ->
            pack.id.takeIf { from in pack.languages && packages.installedPath(it) != null }
        }.toSet() else emptySet()
        val selected = SpeechPolicy(totalMemory, projectionGflops, memorySaving).select(choice)
        val desired = RecognitionRouting.compatibleId(packages.catalog, from, selected, translationPlanId,
            scope, installed, choice=="automatic")
        if (choice=="automatic" && packages.restored.value) {
            if (desired != null && packages.installedPath(desired)==null) {
                val compact = RecognitionRouting.resolveId(from,"tinyasr",translationPlanId,scope,installed)
                RecognitionRouting.installedFallback(packages.catalog,from,desired,compact,
                    allowFullWhisper=selected=="whisper") { packages.installedPath(it)!=null }?.let { return it }
            }
        }
        return desired
    }

    fun fluidFallback(from: String, longRecording: Boolean): String? {
        val scores = savedCalibration(from)?.scores.orEmpty()
        val installed = packages.catalog.filter {
            it.category == PackageCategory.RECOGNITION && it.backend in setOf("tinyasr", "whisper", "gigaam", "parakeet") &&
                it.supports(from) && it.unavailableReason == null && packages.installedPath(it.id) != null
        }
        return CalibrationPolicy.fluidFallback(installed.map { it.id }.toSet(), baselineRecognitionPackageId(from),
            scores, longRecording, CalibrationPolicy.broadQuality(from, installed))
    }
}

/** Caller holds the package lease. No UI, history or network operations belong in this dispatch. */
internal fun OfflineMedia.recognizeInstalled(
    app: Application, pack: OfflinePackage, path: File, samples: FloatArray,
    from: String, repair: Boolean, cancelled: () -> Boolean,
): Transcript {
    fun find(predicate: (File) -> Boolean) = path.walkTopDown().first { it.isFile && predicate(it) }
    return when (pack.backend) {
        FluidExperimentPackage.BACKEND -> transcribeFluidSpeechPro(path.path, samples, from, cancelled)
        "tinyasr" -> transcribeTiny(TinySpeechPack.fromId(pack.id), path.path,
            { app.assets.open(TinySpeechPack.VAD).use { it.readBytes() } }, samples, from, cancelled)
        "gigaam", "parakeet" -> {
            val vad = speechDetector(app)
            if (pack.backend == "parakeet") transcribeParakeet(path.path, samples, vad.path, from, cancelled)
            else transcribeGigaAM(path.path, samples, vad.path, cancelled).let {
                if (it.language == "ru") it.copy(text = RussianSpokenNumbers.normalize(it.text)) else it
            }
        }
        "omnilingual" -> transcribeOmnilingual(find { it.extension == "onnx" }.path,
            find { it.name == "tokens.txt" }.path, samples, from, cancelled)
        "whisper" -> transcribe((if (path.isFile) path else find { it.extension == "bin" }).path,
            samples, pack.runtimeLanguage(from), repair, isCancelled = cancelled)
        else -> error("Unsupported recognition backend")
    }
}
