package org.openoffline.translator.android

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.net.toUri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.inference.IndexLanguages
import org.openoffline.translator.inference.TinySpeechPack
import org.openoffline.translator.inference.OfflineMedia

/** Sizes in the app language: «ГБ/МБ» with a decimal comma in Russian, «GB/MB» in English. */
@Composable private fun bytes(value:Long):String {
    val locale=java.util.Locale.forLanguageTag(LocalUiLanguage.current)
    return if(value>=1_000_000_000)String.format(locale,"%.2f\u00A0%s",value/1e9,tr("ГБ","GB")) else String.format(locale,"%.1f\u00A0%s",value/1e6,tr("МБ","MB"))
}
@Composable internal fun rememberPackageDownload(state: TranslatorState, afterStart: () -> Unit = {}): PackageDownloadRequest {
    val context = LocalContext.current
    val latestAfterStart by rememberUpdatedState(afterStart)
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    return rememberDownloadRequest(state.packages, { DownloadAccess.snapshot(context) },
        state.allowCellular, state::changeAllowCellular) { ids, approved ->
        if (ids.isEmpty()) latestAfterStart()
        else state.startPackages(ids, approved, { lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED) }) {
            latestAfterStart()
        }
    }
}

/** Only a tap on the notification action can open Android's permission dialog. */
@Composable internal fun DownloadNotificationOption() {
    if (android.os.Build.VERSION.SDK_INT < 33) return
    val gate = rememberRuntimePermission(Manifest.permission.POST_NOTIFICATIONS)
    if (!gate.granted) {
        Note(tr("Уведомления о готовности моделей необязательны."))
        TextButton(onClick = gate.allow, modifier = Modifier.testTag("download.notifications")) {
            Text(if (gate.settingsRequired) tr("Открыть настройки Android") else tr("Уведомить о готовности моделей"))
        }
    }
}

internal class PackageDownloadRequest(
    private val readNetwork: () -> DownloadNetwork,
    private val submit: (List<String>, Long?, DownloadNetwork?) -> Unit
) {
    /** Hints and aggregate actions without the package list need a size review. */
    operator fun invoke(ids: List<String>) = submit(ids, null, null)

    /** The named packages and their upper bound must be visible beside this explicit action. */
    @Composable fun reviewed(ids: List<String>, shownBytes: Long): () -> Unit {
        val presented = remember(ids, shownBytes) { readNetwork() }
        return { submit(ids, shownBytes, presented) }
    }
}

@Composable internal fun rememberDownloadRequest(
    packages: PackageRepository, networkState: () -> DownloadNetwork,
    allowCellular: Boolean, changeAllowCellular: (Boolean) -> Unit, start: (List<String>, DownloadNetwork?) -> Unit
): PackageDownloadRequest {
    val context = LocalContext.current
    val readNetwork by rememberUpdatedState(networkState)
    var confirm by rememberSaveable { mutableStateOf<List<String>>(emptyList()) }
    var spaceWarning by rememberSaveable { mutableStateOf<String?>(null) }
    var network by remember { mutableStateOf(DownloadNetwork(DownloadNetworkState.UNKNOWN)) }
    LaunchedEffect(confirm) {
        while (confirm.isNotEmpty()) {
            network = readNetwork()
            kotlinx.coroutines.delay(500)
        }
    }
    fun submit(ids: List<String>, approved: DownloadNetwork, cellular: Boolean) {
        val warning = packages.spaceWarning(ids)
        spaceWarning = warning
        if (warning != null) {
            network = approved
            confirm = ids
        } else {
            confirm = emptyList()
            if (approved.state.requiresCellularConsent) changeAllowCellular(cellular)
            start(ids, approved)
        }
    }
    if (confirm.isNotEmpty()) {
        val presented = network
        val size = packages.maximumDownloadBytes(confirm)
        val titles = packages.catalog.filter { it.id in confirm && it.id != PackageCatalog.VOX_ID && packages.installedPath(it.id) == null }
        key(presented) {
            DownloadConfirmation(
                presented.state, size, allowCellular,
                packages = titles, spaceWarning = spaceWarning,
                openSettings = { openNetworkSettings(context) },
                refresh = { network = readNetwork() },
                dismiss = { confirm = emptyList(); spaceWarning = null },
                download = { cellular ->
                    val current = readNetwork()
                    if (current != presented) {
                        network = current
                    } else if (confirm.isNotEmpty() && current.state.canDownload(cellular)) {
                        submit(confirm, current, cellular)
                    }
                }
            )
        }
    }
    return PackageDownloadRequest(readNetwork) { ids, shownBytes, shownNetwork ->
        val requests = ids.distinct().filterNot { packages.states.value[it]?.busy == true }
        when {
            ids.isEmpty() -> start(emptyList(), null)
            requests.isEmpty() || confirm.isNotEmpty() -> Unit
            else -> {
                val maximum = packages.maximumDownloadBytes(requests)
                if (maximum == 0L) start(requests, null)
                else {
                    val current = readNetwork()
                    if (requests == ids && shownBytes == maximum && shownNetwork == current && current.state.canDownload(false)) {
                        submit(requests, current, false)
                    } else {
                        network = current
                        spaceWarning = null
                        confirm = requests
                    }
                }
            }
        }
    }
}

private fun openNetworkSettings(context: Context): Boolean {
    for (action in listOf(Settings.Panel.ACTION_INTERNET_CONNECTIVITY, Settings.ACTION_WIRELESS_SETTINGS)) {
        try {
            context.startActivity(Intent(action))
            return true
        } catch (_: ActivityNotFoundException) {
            // Some devices ship without the Internet panel.
        } catch (_: SecurityException) {
            // A managed device may restrict system settings.
        }
    }
    return false
}

@Composable internal fun DownloadConfirmation(
    network: DownloadNetworkState, size: Long, allowCellular: Boolean,
    openSettings: () -> Boolean, refresh: () -> Unit, dismiss: () -> Unit, download: (Boolean) -> Unit,
    spaceWarning: String? = null, packages: List<OfflinePackage> = emptyList()
) {
    val offline = !network.canDownload(true)
    val metered = !offline && network.requiresCellularConsent
    var cellular by rememberSaveable(network) { mutableStateOf(allowCellular) }
    var manualCheck by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = dismiss,
        title = {
            Text(when {
                offline -> tr("Нет подключения к интернету")
                metered -> tr("Загрузка без обычного Wi-Fi")
                else -> tr("Скачать модели")
            })
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(tr("Будет скачано до ", "Download up to ") + bytes(size), modifier = Modifier.testTag("download.confirm.bytes"))
                if (offline) {
                    Note(tr("Подключитесь к Wi-Fi или мобильной сети. Вернитесь в Kat и нажмите «Скачать»."))
                } else {
                    PackageMessages.display(spaceWarning, LocalUiLanguage.current)?.let { message ->
                        Text(message, color = MaterialTheme.colorScheme.error,
                            modifier = Modifier.testTag("download.confirm.space").semantics { liveRegion = LiveRegionMode.Polite })
                    }
                    if (metered) {
                        Note(tr("Подключение может использовать мобильный трафик. Чтобы скачать модели через него, разрешите мобильный интернет."))
                        ToggleRow(tr("Разрешить мобильный интернет"), cellular, tag = "download.confirm.cellular") { cellular = it }
                    }
                    packages.forEach { pack -> Text(tr(pack.title), modifier = Modifier.testTag("download.confirm.package." + pack.id)) }
                    Note(tr("Установленные пакеты не скачиваются повторно. При продолжении прерванной загрузки может потребоваться скачать файл заново."))
                }
            }
        },
        confirmButton = {
            if (offline) {
                TextButton(onClick = {
                    if (manualCheck) refresh() else manualCheck = !openSettings()
                }, modifier = Modifier.testTag("download.confirm.network")) {
                    Text(if (manualCheck) tr("Проверить снова") else tr("Настройки сети"))
                }
            } else {
                TextButton(onClick = { download(cellular) }, enabled = network.canDownload(cellular),
                    modifier = Modifier.testTag("download.confirm.start")) { Text(tr("Скачать")) }
            }
        },
        dismissButton = {
            TextButton(onClick = dismiss, modifier = Modifier.testTag("download.confirm.cancel")) {
                Text(tr("Отмена", "Cancel"))
            }
        }
    )
}
/** A downloaded model is available for comparison, not a second conflicting Auto recommendation. */
internal fun fluidRecommendationTitle(phase:PackagePhase,recommended:Boolean,language:String):String =
    UiStrings.text(when {
        phase==PackagePhase.INSTALLED -> "Fluid Speech Pro · установлена"
        recommended -> "Рекомендуется: Fluid Speech Pro"
        else -> "Fluid Speech Pro · предварительная версия"
    },language=language)

/** Shared discoverability surface. No download starts without the ordinary size/network confirmation. */
@Composable internal fun FluidRecommendation(state:TranslatorState, surface:String, languages:Set<String> = setOf(state.currentSource),
                                               requestAuto:Boolean=state.automaticRecognitionRequested, compact:Boolean=false) {
    val states by state.packages.states.collectAsState()
    val restored by state.packages.restored.collectAsState()
    val pack=state.packages.catalog.firstOrNull { it.id==FluidExperimentPackage.ID } ?: return
    val status=states[pack.id] ?: PackageStatus()
    val recommended=state.fluidRecommendationFor(languages,requestAuto)
    if(compact && (!recommended || status.phase==PackagePhase.INSTALLED))return
    val download=rememberPackageDownload(state)
    Column(Modifier.fillMaxWidth().testTag("fluid.$surface.card"),verticalArrangement=Arrangement.spacedBy(4.dp)) {
        Text(fluidRecommendationTitle(status.phase,recommended,state.uiLanguage),
            color=KatAccent,fontSize=15.sp,fontWeight=FontWeight.SemiBold)
        if(!compact) {
            Note(tr("Быстрое распознавание коротких записей вместо тяжёлого Whisper. 25 языков, до 30 секунд. Размер: ","Fast short utterance recognition as an alternative to heavyweight Whisper. 25 languages, up to 30 seconds. Size: ")+bytes(pack.downloadBytes))
            if(!state.fluidDeviceEligible)Note(tr("Для Авто нужна совместимая память и выключенная экономия памяти.","Auto requires sufficient device memory and memory saving disabled."))
            else if(!requestAuto)Note(tr("Ручной выбор не меняется автоматически.","Your manual model selection will not change automatically."))
            else if(!recommended)Note(tr("Автовыбор зависит от языка и направления; требуется явно выбранный поддерживаемый язык.","Auto depends on the selected language and direction; a supported explicit language is required."))
        }
        if(recommended && !compact && status.phase!=PackagePhase.INSTALLED)Note(tr("После проверки загрузки Авто выберет подходящий распознаватель само. Модели и настройки сохраняются.","After download and verification, Auto selects the suitable recognizer itself. Existing models and settings remain."))
        if(status.phase==PackagePhase.INSTALLED)Status(tr("Скачано и проверено"))
        else if(status.busy) { CatProgress(status.progress);Note(bytes(status.downloadedBytes)+" / "+bytes(status.totalBytes)) }
        else TextButton(onClick=download.reviewed(listOf(pack.id),pack.downloadBytes),enabled=restored && !state.busy && !state.recording,
            modifier=Modifier.testTag("fluid.$surface.download")) {
            Text(if(status.phase==PackagePhase.PAUSED)tr("Продолжить скачивание") else tr("Скачать Fluid Speech Pro · ","Download Fluid Speech Pro · ")+bytes(pack.downloadBytes))
        }
        PackageMessages.display(status.message,state.uiLanguage)?.let { Note(it) }
    }
}

@Composable private fun rememberDownload(state:TranslatorState)=rememberPackageDownload(state)
@Composable internal fun ModelsSheet(state:TranslatorState, showRecognition:Boolean, navigate:(String)->Unit) {
    val context=LocalContext.current
    val states by state.packages.states.collectAsState()
    val restored by state.packages.restored.collectAsState()
    val download=rememberDownload(state)
    val plan=state.setupPlan(state.languageSetup.withActivePair(state.pairSource,state.target));val progress=plan.summary(states)
    val catalog=state.packages.catalog
    // The recognition settings link shows just the speech packages, with the same actions.
    val speech = listOf(FluidExperimentPackage.BACKEND, "tinyasr", "whisper", "gigaam", "parakeet", "coreml").flatMap { backend ->
        catalog.filter { it.backend == backend && PackageCatalog.showRecognitionPackage(it,states[it.id],state.selectedRecognition()) }
    }
    LazyColumn(Modifier.fillMaxSize().testTag("models.list"),contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
        if (!showRecognition) {
            item {
                Group("") {
                    TextButton(contentPadding=GroupActionPadding,onClick={navigate("setup")},modifier=Modifier.testTag("models.languageSetup")) { Text(tr("Настроить языки и загрузку")) }
                    DownloadNotificationOption()
                    ToggleRow(tr("Разрешить мобильный интернет"),state.allowCellular,tag="models.allowCellular",action=state::changeAllowCellular)
                    if(!restored)Text(tr("Проверяю модели…"))
                    else if(progress.busy) {
                        CatProgress(progress.fraction)
                        TextButton(contentPadding=GroupActionPadding,onClick={state.packages.catalog.filter { states[it.id]?.busy==true }.forEach { state.packages.pause(it.id) }}) { Text(tr("Приостановить скачивание")) }
                    } else if(!progress.ready)TextButton(contentPadding=GroupActionPadding,onClick={download(plan.ids)},enabled=plan.isValid,modifier=Modifier.testTag("models.downloadAll")) { Text(tr("Скачать модели · ")+bytes(progress.remainingBytes)) }
                    else Status(tr("Пакеты для перевода готовы"))
                    ErrorText(state)
                }
            }
            item {
                Group(tr("Модель перевода")) {
                    val automatic = state.translationModel == AUTO_TRANSLATION
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 48.dp)
                            .selectable(automatic, enabled = restored && !state.busy, role = Role.RadioButton) {
                                state.selectTranslation(AUTO_TRANSLATION)
                            }.testTag("model.select.auto"),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            val active = if (automatic && restored) state.resolvedPairModel?.let { " · " + translationChoiceName(it) }.orEmpty() else ""
                            Text(tr("Авто") + active, fontWeight=FontWeight.SemiBold)
                            Note(tr("Рекомендуется","Recommended"))
                        }
                        if (automatic) KatIcon("check")
                    }
                    catalog.filter { it.category==PackageCategory.TRANSLATION }.sortedBy { it.backend!="vox" }.forEach { pack ->
                        val chosen = state.translationModel == pack.backend
                        val available = pack.unavailableReason == null && restored && !state.busy
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f).heightIn(min = 48.dp)
                                .selectable(chosen, enabled = available, role = Role.RadioButton) {
                                    state.selectTranslation(pack.backend)
                                }.testTag("model.select.${pack.id}")) {
                                Text(tr(pack.title),fontWeight=FontWeight.SemiBold,modifier=Modifier.testTag(if(pack.backend in PackageCatalog.INDEX_MODELS)"model.${pack.backend}" else "model.${pack.id}"))
                                Note(bytes(pack.downloadBytes)+" · "+languageCount(pack.languages.size))
                                if(pack.backend=="vox") Note(tr("VoxNexus встроен в приложение. Проверяйте имена, числа и даты."))
                                pack.unavailableReason?.let { Note(tr(it,pack.unavailableReasonEnglish)) }
                            }
                            if (chosen) KatIcon("check")
                            GlyphButton("info", tr("Подробнее о ") + tr(pack.title), "model.info.${pack.id}", size=48) {
                                navigate("modelInfo:${pack.id}")
                            }
                        }
                    }
                    catalog.firstOrNull { it.backend==state.translationModel }?.sourceURL?.takeIf { it.isNotEmpty() }?.let { link -> TextButton(contentPadding=GroupActionPadding,onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(link)))}) { Text(tr("О модели и лицензии")) } }
                    TextButton(contentPadding=GroupActionPadding,onClick=state::unload,enabled=state.modelReady && !state.busy,modifier=Modifier.testTag("model.unload")) { Text(tr("Выгрузить из памяти")) }
                    SettingsHelp("models") {
                        Note(tr("Модели выполняют перевод на Android. После скачивания сеть для перевода не нужна.","Models translate on Android. Translation needs no network after downloading."))
                        if (catalog.any { it.backend == "vox" }) Note(tr("Для поддерживаемых пар Kat выбирает VoxNexus. Для остальных нужен Index 9B или онлайн-перевод через ChatGPT."))
                        Note(tr("Число языков заявлено авторами моделей. Озвучка и камера имеют отдельные ограничения.","Language coverage is reported by model authors. Speech and camera have separate limitations."))
                        Note(tr("Выбор другой модели освобождает память предыдущей. Скачанные файлы остаются на телефоне; удалить их можно отдельной кнопкой ниже."))
                    }
                }
            }
            items(catalog.filter { it.backend=="index" },key={it.id}) { PackagePanel(state,it,states[it.id],download) }
        }
        item {
            Column(Modifier.testTag("models.speech")) {
                Group(tr("Распознавание речи")) {
                    Note(tr("Авто выбирает установленную модель по языку, устройству и записи. Ручной выбор сохраняется.","Auto selects an installed model according to language, device and recording. Manual choices are preserved."))
                    if (showRecognition) ErrorText(state)
                }
            }
        }
        items(speech, key = { it.id }) { PackagePanel(state, it, states[it.id], download) }
        item { Group(tr("Дополнительное распознавание")) { Note(tr("Meta Omnilingual добавляет голосовой ввод для дополнительных языков. Новые направления экспериментальные; язык выбирается вручную.","Meta Omnilingual adds voice input for additional languages. These directions are experimental; select the language manually.")) } }
        items(catalog.filter { it.backend=="omnilingual" },key={it.id}) { PackagePanel(state,it,states[it.id],download) }
        item { Group(tr("Офлайн и восстановление")) { Note(tr("Приостановленную загрузку можно продолжить, если сервер сохранил данные. Изменение мобильной сети применяется только к новой загрузке. Выбор, скачивание и удаление голосов доступны в настройках → Голоса и образцы.")) } }
    }
}
@Composable private fun PackagePanel(state:TranslatorState,pack:OfflinePackage,status:PackageStatus?,download:PackageDownloadRequest,voiceLanguage:String?=null) {
    val context=LocalContext.current
    val restored by state.packages.restored.collectAsState()
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    var remove by remember { mutableStateOf(false) }
    val importer=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if(uri!=null) {
            try { context.contentResolver.takePersistableUriPermission(uri,Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch(_:SecurityException) { }
            state.importPackage(pack.id,uri) { lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED) }
        }
    }
    Group(if(voiceLanguage==null)tr(pack.title) else "") {
        if(voiceLanguage!=null)Text(tr(pack.title),fontSize=KatType.sectionTitle,fontWeight=FontWeight.SemiBold)
        SettingRow(tr("Загрузка","Download"),bytes(pack.downloadBytes))
        if(voiceLanguage!=null) {
            if(pack.backend=="wayu")MenuSetting(tr("Голос Wayu"),state.wayuVoice,OfflineMedia.wayuVoices.map { it to it.replace('_',' ') },"voices.wayu.speaker",state::selectWayu)
            state.previewId(pack,voiceLanguage)?.let { id -> TextButton(onClick={state.playPreview(id)},modifier=Modifier.testTag("voices.preview.$voiceLanguage.${pack.id}")) { Text(if(state.playingFile==id)tr("Остановить образец") else tr("Послушать образец")) } }
            if(state.selectedVoice(voiceLanguage)==pack.id)Status(tr("Выбрано","Selected"))
        }
        if(pack.sourceURL.isNotEmpty())TextButton(contentPadding=GroupActionPadding,onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(pack.sourceURL)))}) { Text(when {
            voiceLanguage==null -> tr("О модели и лицензии")
            pack.backend=="wayu" -> "Wayu Kokoro · Apache 2.0"
                pack.backend=="makham" -> "PyThaiNLP · MakHam · Apache 2.0"
            pack.backend=="supertonic" -> "Supertonic 3 · OpenRAIL-M"
            pack.id=="mms-tts-ban-onnx" -> "Meta MMS · CC BY-NC 4.0"
            pack.id=="vits-piper-zh_CN-huayan-medium" -> tr("Huayan · условия исходных данных не указаны")
            else -> tr("Источник и условия голоса")
        }) }
        if(pack.license.isNotEmpty())Note(pack.license)
        if(pack.id==FluidExperimentPackage.ID)Note(tr("Быстрая модель (предварительная версия): 25 языков, одна запись до 30 секунд с явно выбранным языком. Автоопределение языка недоступно. В быстрой настройке можно сравнить Fluid с другими скачанными моделями для русского и украинского на подходящем устройстве. Ручной выбор сохраняется. Для длинных записей или неясного текста Авто использует другой проверенный распознаватель, если он установлен.","Fast preview model: 25 languages, one recording up to 30 seconds with an explicitly chosen language. No automatic language detection. In Quick Setup you can compare Fluid with other downloaded recognizers for Russian and Ukrainian on compatible devices; manual choices remain. For long or uncertain recognition, Auto uses another verified installed recognizer if available."))
        if(voiceLanguage!=null && pack.backend=="wayu")Note(tr("12 голосов. Незнакомые имена на латинице звучат приблизительно. Коды и сложные сочетания читаются по буквам."))
        if(voiceLanguage!=null && pack.backend=="omnivoice")Note(tr("Общий пакет OmniVoice скачивается один раз. Требует больше памяти и времени, чем лёгкие голоса; качество зависит от языка. Даже короткая фраза может обрабатываться больше минуты.","The shared OmniVoice package downloads once. It uses more memory and time than lightweight voices; quality depends on the language. Even a short phrase may take more than a minute."))
        if(voiceLanguage=="ban") {
            TextButton(contentPadding=GroupActionPadding,onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse("https://huggingface.co/willwade/mms-tts-multilingual-models-onnx")))}) { Text(tr("Преобразование в ONNX: Will Wade")) }
            Note(tr("Экспериментальный балийский голос для текста латиницей и некоммерческого использования. Произношение пока не проверено носителем языка."))
        } else if(voiceLanguage!=null && (pack.backend in setOf("mms","omnivoice") || (pack.backend=="piper" && pack.license.isNotEmpty())))Note(tr("Экспериментальный голос. Синтез проверен; произношение пока не проверено носителем языка."))
        if(pack.unavailableReason!=null)Note(tr(pack.unavailableReason,pack.unavailableReasonEnglish))
        else {
            if(status?.busy==true || status?.phase==PackagePhase.PAUSED)CatProgress(status.progress.takeIf { status.phase==PackagePhase.DOWNLOADING || status.phase==PackagePhase.PAUSED })
            status?.let {
                Text(if(it.phase==PackagePhase.INSTALLED)tr("Скачано и проверено") else phaseName(it.phase),color=if(it.phase==PackagePhase.INSTALLED)KatAccent else Muted,
                    modifier=if(it.phase==PackagePhase.INSTALLED)Modifier.testTag("model.installed.${pack.id}") else Modifier)
                if(it.busy || it.phase==PackagePhase.PAUSED)Note(bytes(it.downloadedBytes)+" / "+bytes(it.totalBytes))
            }
            PackageMessages.display(status?.message,state.uiLanguage)?.let { Note(it) }
            if(status?.phase==PackagePhase.INSTALLED) {
                if(pack.category==PackageCategory.RECOGNITION)TextButton(contentPadding=GroupActionPadding,onClick={state.selectRecognition(pack.id)},enabled=!state.busy && state.selectedRecognition()!=pack.id,modifier=Modifier.testTag("recognition.${pack.id}.select")) {
                    Text(if(state.selectedRecognition()==pack.id)tr("Выбрано","Selected") else tr("Использовать для распознавания","Use for recognition"))
                }
                if(voiceLanguage!=null)TextButton(contentPadding=GroupActionPadding,onClick={state.selectVoice(voiceLanguage,pack.id)},enabled=state.selectedVoice(voiceLanguage)!=pack.id,modifier=Modifier.testTag("voice.$voiceLanguage.${pack.id}.select")) { Text(tr("Использовать этот голос")) }
                TextButton(contentPadding=GroupActionPadding,onClick={remove=true},modifier=Modifier.testTag("models.remove.${pack.id}")) { Text(if(voiceLanguage!=null)tr("Удалить голос") else tr("Удалить"),color=Color(0xFFFF6961)) }
            } else if(status?.busy==true)TextButton(contentPadding=GroupActionPadding,onClick={state.packages.pause(pack.id)}) { Text(tr("Пауза")) }
            else TextButton(contentPadding=GroupActionPadding,onClick=download.reviewed(listOf(pack.id), pack.downloadBytes),enabled=restored && !state.busy,modifier=Modifier.testTag(if(voiceLanguage!=null)"voices.download.${pack.id}" else "models.download.${pack.id}")) { Text(if(status?.phase==PackagePhase.PAUSED)tr("Продолжить скачивание") else if(voiceLanguage!=null)tr("Скачать голос") else tr("Скачать")) }
            if(status?.busy==true || status?.phase==PackagePhase.PAUSED)TextButton(contentPadding=GroupActionPadding,onClick={state.packages.cancel(pack.id)}) { Text(tr("Отменить скачивание")) }
            if(status?.busy!=true && voiceLanguage==null)TextButton(contentPadding=GroupActionPadding,onClick={importer.launch(arrayOf("*/*"))},modifier=Modifier.testTag(if(pack.backend=="index")"models.import" else "models.import.${pack.id}")) { Text(tr("Импорт","Import")) }
        }
    }
    if(remove)AlertDialog(onDismissRequest={remove=false},title={Text(if(voiceLanguage!=null)tr("Удалить голос?") else tr("Удалить пакет?"))},text={Text(if(voiceLanguage!=null)
        (if(pack.languages.size>1)tr("Общий пакет удалится для всех использующих его языков. ") else "")+tr("Голос можно скачать снова. После удаления выбранного голоса озвучка будет недоступна, пока вы не скачаете его или не выберете другой.")
        else tr("Перед удалением активная обработка остановится. Пакет можно скачать снова."))},confirmButton={TextButton(onClick={state.removePackage(pack.id);remove=false}) { Text(tr("Удалить")) }},dismissButton={TextButton(onClick={remove=false}) { Text(tr("Отмена","Cancel")) }})
}
@Composable internal fun VoiceSettingsSheet(state:TranslatorState,initialLanguage:String?=null) {
    DisposableEffect(state) { onDispose { state.stopPreview() } }
    val states by state.packages.states.collectAsState();val restored by state.packages.restored.collectAsState()
    val download=rememberDownload(state)
    val byLanguage=state.voicesByLanguage
    // Do not re-read every preference on each progress update or search keystroke.
    val installed by remember(state) { derivedStateOf {
        states.filterValues { it.phase==PackagePhase.INSTALLED }.keys
    } }
    val choices by remember(state,installed) { derivedStateOf { state.voiceSelection() } }
    val current=remember(choices,byLanguage) { PackageVoiceDownloads.plan(state.packages.catalog,choices) }
    // A shared voice finishing first can change the defaults for other languages.
    // Keep progress and Pause attached to the original batch until it stops.
    var batch by rememberSaveable { mutableStateOf<List<String>>(emptyList()) }
    val active=remember(batch,state) { state.packages.catalog.filter { it.id in batch } }
    val plan=if(active.any { states[it.id]?.busy==true }) current.copy(packages=active) else current
    val progress=plan.summary(states)
    val uiLanguage=LocalUiLanguage.current
    val index=remember(uiLanguage) { LanguagePickerIndexCache.index(TranslationLanguages.online,uiLanguage,LanguagePickerIndex.Order.DISPLAY) }
    var query by rememberSaveable { mutableStateOf("") }
    val languages=remember(index,byLanguage,query,state.pairSource,state.target) {
        voiceLanguageOrder(index,byLanguage.keys,query,state.pairSource,state.target)
    }
    val scroll=rememberLazyListState()
    val overview=query.isBlank()
    LaunchedEffect(query,initialLanguage) {
        val anchor=if(overview) initialLanguage?.let(languages::indexOf) ?: -1 else -1
        scroll.scrollToItem(if(anchor>=0)anchor+1 else 0)
    }
    Column(Modifier.fillMaxSize()) {
        LanguageSearchField(query,"voices.search",Modifier.padding(horizontal=20.dp)) { query=it }
        LazyColumn(Modifier.weight(1f).fillMaxWidth().testTag("voices.list"),state=scroll,
            contentPadding=PaddingValues(start=20.dp,end=20.dp,bottom=20.dp),verticalArrangement=Arrangement.spacedBy(24.dp)) {
        if(overview)item { Group(tr("Все языки")) {
            val ready=choices.values.count { it in installed }
            Text(tr("Готово языков: %@ из %@", "Languages ready: %@ of %@", (ready), (languages.size)),modifier=Modifier.testTag("voices.coverage"))
            if(progress.busy) { CatProgress(progress.fraction);Note(bytes(progress.receivedBytes)+tr(" из ")+bytes(progress.totalBytes));TextButton(contentPadding=GroupActionPadding,onClick={plan.ids.forEach(state.packages::pause)}) { Text(tr("Приостановить скачивание голосов")) } }
            else if(!progress.ready) { TextButton(contentPadding=GroupActionPadding,onClick={batch=plan.ids;download(batch)},enabled=restored && plan.ids.isNotEmpty(),modifier=Modifier.testTag("voices.downloadAll")) { Text(tr("Скачать недостающие голоса")) };Note(bytes(progress.remainingBytes)) }
            SettingsHelp("voices") {
                Note(tr("Образцы доступны до скачивания и смены голоса."))
                Note(tr("Supertonic и OmniVoice — общие пакеты для нескольких языков. Остальные голоса скачиваются отдельно. Ваш выбор голоса сохраняется."))
            }
            ErrorText(state)
        } }
        if(languages.isEmpty())item { Note(tr("Язык не найден")) }
        items(languages,key={it}) { language ->
            Box(Modifier.fillMaxWidth().testTag("voices.language.$language")) {
                Group(if(language=="ban")tr("Балийский","Balinese") else state.languageName(language)) {
                    byLanguage.getValue(language).forEach { PackagePanel(state,it,states[it.id],download,language) }
                }
            }
        }
        if(languages.isNotEmpty()) item { Note(tr("Голос скачивается только по нажатию. Образец создан этой же моделью заранее; время синтеза на вашем телефоне измеряется отдельно.")) }
        }
    }
}

/** Voice coverage also includes languages outside the offline translation catalog. */
internal fun voiceLanguageOrder(index:LanguagePickerIndex, supported:Set<String>, query:String,
                                source:String, target:String):List<String> {
    val result=index.rankedMatches(query).map { it.id }.filter { it in supported }
    if(query.isNotBlank())return result
    return (listOf(source,target)+result+supported).distinct().filter { it in supported }
}

/** Include active, paused and interrupted tasks, not the whole model library.
 * Stable ordering avoids moving the tapped controls within a phase group. */
internal fun pendingDownloadPackages(catalog:List<OfflinePackage>,states:Map<String,PackageStatus>) =
    catalog.filter { pack ->
        pack.unavailableReason==null && states[pack.id]?.let {
            it.busy || it.phase==PackagePhase.PAUSED || it.phase==PackagePhase.ERROR
        }==true
    }.sortedBy { pack ->
        when {
            states[pack.id]?.busy==true -> 0
            states[pack.id]?.phase==PackagePhase.PAUSED -> 1
            else -> 2
        }
    }

@Composable internal fun DownloadsSheet(state:TranslatorState) {
    val states by state.packages.states.collectAsState()
    val restored by state.packages.restored.collectAsState()
    val request=rememberDownload(state)
    val queue=pendingDownloadPackages(state.packages.catalog,states)
    LazyColumn(Modifier.fillMaxSize().testTag("downloads.list"),contentPadding=PaddingValues(20.dp),
        verticalArrangement=Arrangement.spacedBy(16.dp)) {
        item {
            Group("") {
                DownloadNotificationOption()
                ToggleRow(tr("Разрешить мобильный интернет"),state.allowCellular,
                    tag="downloads.allowCellular",action=state::changeAllowCellular)
                if(!restored)Text(tr("Проверяю модели…"))
                else if(queue.isEmpty())Text(tr("Нет активных загрузок"),modifier=Modifier.testTag("downloads.empty"))
                else if(queue.any { states[it.id]?.busy==true }) {
                    TextButton(onClick=state.packages::pauseAll,contentPadding=GroupActionPadding,
                        modifier=Modifier.testTag("downloads.pauseAll")) { Text(tr("Приостановить скачивание")) }
                }
            }
        }
        items(queue,key={it.id}) { pack ->
            val status=states[pack.id] ?: return@items
            DownloadQueueEntry(pack,status,state.uiLanguage,restored && !state.busy,request,
                pause={state.packages.pause(pack.id)},cancel={state.packages.cancel(pack.id)})
        }
        item { ErrorText(state) }
    }
}

@Composable internal fun DownloadQueueEntry(pack:OfflinePackage,status:PackageStatus,language:String,
    canStart:Boolean,request:PackageDownloadRequest,pause:()->Unit,cancel:()->Unit) {
    Group(tr(pack.title)) {
        Column(Modifier.testTag("downloads.package.${pack.id}"),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            SettingRow(tr("Загрузка","Download"),bytes(pack.downloadBytes))
            Text(phaseName(status.phase),color=Muted)
            if(status.busy || status.phase==PackagePhase.PAUSED) {
                CatProgress(status.progress.takeIf { status.phase in setOf(PackagePhase.DOWNLOADING,PackagePhase.PAUSED) })
                Note(bytes(status.downloadedBytes)+" / "+bytes(status.totalBytes.coerceAtLeast(pack.downloadBytes)))
            }
            PackageMessages.display(status.message,language)?.let { Note(it) }
            if(status.busy)TextButton(onClick=pause,
                contentPadding=GroupActionPadding,modifier=Modifier.testTag("downloads.pause.${pack.id}")) { Text(tr("Пауза")) }
            else TextButton(onClick=request.reviewed(listOf(pack.id),pack.downloadBytes),enabled=canStart,
                contentPadding=GroupActionPadding,modifier=Modifier.testTag("downloads.resume.${pack.id}")) {
                Text(if(status.phase==PackagePhase.PAUSED)tr("Продолжить скачивание") else tr("Скачать"))
            }
            if(status.busy || status.phase==PackagePhase.PAUSED)TextButton(onClick=cancel,
                contentPadding=GroupActionPadding,modifier=Modifier.testTag("downloads.cancel.${pack.id}")) { Text(tr("Отменить скачивание")) }
        }
    }
}

@Composable internal fun OcrModelsSheet(state:TranslatorState) {
    val states by state.packages.states.collectAsState();val download=rememberDownload(state)
    LazyColumn(Modifier.fillMaxSize().testTag("ocr.list"),contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(24.dp)) {
        item { Group("Google ML Kit") {
            SettingRow(tr("Распознавание", "Text recognition"),tr("Встроено · без интернета", "Built in · offline"))
            Note(tr("Для поддерживаемых языков используется автоматически: латиница, китайский, японский, корейский и деванагари. Отдельная загрузка не нужна.", "Used automatically for supported languages: Latin, Chinese, Japanese, Korean and Devanagari. No additional download needed."))
            Note(tr("Русский — PP-OCR. Установите русский пакет и быстрый поиск текста mobile. Движок выбирается по исходному языку.", "Russian uses PP-OCR. Install the Russian pack and fast mobile text detector. The source language selects the engine."))
        } }
        items(state.packages.catalog.filter { it.category==PackageCategory.OCR },key={it.id}) { PackagePanel(state,it,states[it.id],download) }
    }
}
@OptIn(ExperimentalLayoutApi::class)
@Composable private fun DeviceCheck(state: TranslatorState, plan: PackageSetupPlan, started: Boolean) {
    val running=state.probing
    var inspect by rememberSaveable { mutableIntStateOf(-1) }
    val step=state.deviceStage.ordinal
    val names=listOf(tr("Память"),tr("Перевод"),tr("Речь"))
    val details=listOf(tr("Скорость чтения и объём памяти помогают подобрать размер модели."),
        tr("Оцениваю скорость перевода. Модель подбирается для каждой пары языков."),
        tr("По скорости обработки речи выбираю между Whisper и TinyASR. Ручной выбор сохраняется."))
    val actions=listOf(tr("Проверяю, сколько памяти доступно и как быстро устройство читает данные."),
        tr("Проверяю, с какой скоростью устройство сможет переводить без интернета."),
        tr("Сравниваю нагрузку при распознавании речи. Микрофон не используется."))
    val stack = stackSettingsLabels()
    Group("") {
        FlowRow(Modifier.fillMaxWidth(), maxItemsInEachRow = if (stack) 1 else 2,
            horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            Row(Modifier.weight(1f).align(Alignment.CenterVertically), verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(9.dp)) {
                Canvas(Modifier.size(20.dp)) {
                    val u=size.minDimension/20f
                    drawCircle(KatAccent,5.4f*u,Offset(10f*u,13f*u))
                    for(i in 0..3)drawCircle(KatAccent,2.1f*u,Offset((2.5f+i*5)*u,if(i==1||i==2)3.5f*u else 7f*u))
                }
                Text(if(running)tr("Подбираю модели") else tr("Проверка устройства"),fontSize=17.sp,fontWeight=FontWeight.SemiBold)
            }
            if(running)Text("${step+1} / 3",fontSize=14.sp,color=Muted,modifier=Modifier.align(Alignment.CenterVertically))
            else TextButton(contentPadding=GroupActionPadding,onClick={ inspect=-1;state.runDeviceProbe() },
                enabled=!started && !state.busy && !state.chatBusy && !state.calibrating,modifier=Modifier.testTag("setup.probe")) {
                Text(if(state.deviceClass==null)tr("Проверить устройство","Check device") else tr("Проверить снова"),fontSize=13.sp)
            }
        }
        // Give equal columns room for the longest localized word, the status icon and its spacing.
        val stageStyle = LocalTextStyle.current.copy(fontSize = 13.sp)
        val labels = rememberTextMeasurer().measure(names.joinToString(" "), stageStyle)
        val stageMinWidth = with(LocalDensity.current) { labels.multiParagraph.intrinsics.minIntrinsicWidth.toDp() } + 17.dp
        FlowRow(Modifier.fillMaxWidth(), maxItemsInEachRow = if (stack) 1 else names.size,
            horizontalArrangement=Arrangement.spacedBy(6.dp), verticalArrangement=Arrangement.spacedBy(4.dp)) {
            names.forEachIndexed { index,name ->
                val current=running && index==step
                val measured=state.probeSamples[DeviceStage.entries[index]] != null
                val done=if(running)index<step else measured
                Column(Modifier.weight(1f).widthIn(min = stageMinWidth).clickable(role=Role.Button) { inspect=if(inspect==index)-1 else index }
                    .testTag("setup.stage.$index"),horizontalAlignment=Alignment.CenterHorizontally) {
                    Box(Modifier.fillMaxWidth().height(4.dp).background(when {
                        done -> KatAccent
                        current -> KatAccent.copy(.55f)
                        else -> Muted.copy(.25f)
                    },RoundedCornerShape(4.dp)))
                    Spacer(Modifier.height(6.dp))
                    Row(Modifier.fillMaxWidth().heightIn(min=38.dp).background(
                        if(current || inspect==index)KatAccent.copy(.11f) else Color.Transparent,RoundedCornerShape(9.dp)),
                        horizontalArrangement=Arrangement.spacedBy(4.dp,Alignment.CenterHorizontally),
                        verticalAlignment=Alignment.CenterVertically) {
                        if(current)CircularProgressIndicator(Modifier.size(13.dp),color=KatAccent,strokeWidth=2.dp)
                        else if(done)KatIcon("check",KatAccent,Modifier.size(13.dp))
                        Text(name,style=stageStyle,textAlign=TextAlign.Center)
                    }
                }
            }
        }
        if(inspect in details.indices)Note(details[inspect])
        if(running) {
            Text(actions[step],fontSize=15.sp,modifier=Modifier.testTag("setup.stage.status")
                .semantics { liveRegion=LiveRegionMode.Polite })
            Note(tr("Без скачивания моделей и записи звука"))
        } else {
            val models=plan.packages.filter { it.category==PackageCategory.TRANSLATION || it.category==PackageCategory.RECOGNITION }
                .map { when(it.backend) {
                    "vox" -> "VoxNexus"
                    "index" -> "Index 9B"
                    "whisper" -> "Whisper"
                    "tinyasr" -> "TinyASR"
                    else -> it.title
                } }.distinct()
            val picked=if(state.onlineVoice)listOf("ChatGPT")+models else models
            Text(picked.joinToString("  ·  "),color=KatAccent,modifier=Modifier.testTag("setup.recommendation"))
            if(state.probeIncomplete) {
                val reason = when (state.probeSamples.filterValues { it == null }.keys.singleOrNull()) {
                    DeviceStage.MEMORY -> tr("Не удалось измерить скорость чтения памяти.")
                    DeviceStage.TRANSLATION -> tr("Не удалось оценить скорость перевода.")
                    DeviceStage.SPEECH -> tr("Не удалось оценить скорость распознавания речи.")
                    null -> tr("Не все проверки завершились. Можно повторить их позже.")
                }
                // Later keeps the saved language pair, even if the draft proposes a different one.
                val canTranslate = !state.planEnabled && state.installed && state.resolvedPairModel != null
                val hint = if (canTranslate) " " + tr("Можно нажать «Позже». Для текущей пары языков уже доступен перевод без интернета на вкладке «Текст».") else ""
                Text(reason + hint, fontSize=13.sp, color=Muted, lineHeight=18.sp,
                    modifier=Modifier.testTag("setup.probe.warning").semantics { liveRegion=LiveRegionMode.Polite })
            }
            if(inspect>=0 && state.showTechnical) {
                val unit=if(inspect==2)"GFLOP/s" else "GB/s"
                state.probeSamples[DeviceStage.entries[inspect]]?.let { Note(names[inspect]+" · %.1f ".format(it)+unit) }
            }
        }
    }
}

/** Keep the action panel pinned only if the form still has room to scroll.
 * In split screen or with a large font, give the form and actions one scroll range. */
@Composable private fun SetupViewport(content: @Composable ColumnScope.(Modifier) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val scroll = rememberScrollState()
        val together = maxHeight < 360.dp * LocalDensity.current.fontScale.coerceAtLeast(1f)
        val scrolling = Modifier.verticalScroll(scroll)
        Column(Modifier.fillMaxSize().then(if (together) scrolling else Modifier)) {
            content(if (together) Modifier.fillMaxWidth() else Modifier.weight(1f).then(scrolling))
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun LanguageSetupSheet(state:TranslatorState,prepareCurrentPair:Boolean = false,done:()->Unit) {
    DisposableEffect(state) {
        state.enterCalibrationSetup()
        onDispose {state.leaveCalibrationSetup()}
    }
    var setup by rememberSaveable(stateSaver=androidx.compose.runtime.saveable.listSaver(save={listOf(it.primaryId,it.targetIds.joinToString(","),it.recognition,it.speech,it.extraPrimaryIds.joinToString(","))},restore={PackageLanguageSetup(it[0] as String,(it[1] as String).split(",").filter { id -> id.isNotEmpty() },it[2] as Boolean,it[3] as Boolean,(it[4] as String).split(",").filter { id -> id.isNotEmpty() })})) { mutableStateOf(state.languageSetup) }
    var started by rememberSaveable { mutableStateOf(false) }
    val states by state.packages.states.collectAsState();val restored by state.packages.restored.collectAsState()
    // Auto assembles translation by device class; an explicit choice is downloaded as selected.
    val selectedTranslation=state.translationModel
    var recognizer by rememberSaveable { mutableStateOf(state.setupRecognizer) }
    // Rechecking hides both language lists while the probe runs. Keep their filters with the draft.
    val primaryQuery = rememberSaveable { mutableStateOf("") }
    val targetQuery = rememberSaveable { mutableStateOf("") }
    // A missing model in the workspace calls for a package plan for that
    // pair, never a change to the user's chosen primary or working direction.
    val pairSource = state.pairSource.takeUnless { it == "auto" } ?: state.cameraSource
    val scope = if (prepareCurrentPair) setup.forPairDownload(pairSource, state.target) else setup
    val plan = state.setupPlan(scope, recognizer)
    val progress=plan.summary(states)
    fun applyDraft() {
        val saved = state.languageSetup
        val switchPair = !prepareCurrentPair && (!state.setupCompleted ||
            setup.primaryId != saved.primaryId || setup.targetIds != saved.targetIds)
        state.applyLanguageSetup(setup, recognizer)
        if (switchPair) {
            state.chooseLanguage(setup.primaryId, true)
            setup.targetIds.firstOrNull { it !in setup.primaryIds }?.let { state.chooseLanguage(it, false) }
        }
    }
    val download=rememberPackageDownload(state) {
        applyDraft()
        started=true
    }
    SetupViewport { form ->
        Column(form.padding(20.dp),verticalArrangement=Arrangement.spacedBy(20.dp)) {
            DeviceCheck(state,plan,started)
            if(state.probing)return@Column
            if(setup.recognition && recognizer=="automatic" && !started) {
                val languages=setup.languages.filter { it in CalibrationPolicy.languages }
                Group(tr("Проверка распознавания","Recognition test")) {
                    Note(tr("Скачанные модели сравниваются по скорости и качеству на образцах речи. Тест запускается только здесь.","Downloaded models are compared on speed and quality using speech samples. Tests run only here."))
                    if(state.calibrating) {
                        Note(languageName(state.calibrationLanguage ?: setup.primaryId)+" · "+tr("Проверка моделей: ","Testing recognition models: ")+state.calibrationProgress)
                        TextButton(onClick=state::cancelRecognitionTest,modifier=Modifier.testTag("setup.recognition.cancel")) {Text(tr("Отменить"))}
                    } else {
                        TextButton(onClick={state.startRecognitionTestsInSetup(languages)},enabled=!state.busy && languages.any(state::canTestRecognition),
                            modifier=Modifier.testTag("setup.recognition.calibration")) {Text(tr("Проверить скорость и качество моделей","Test model speed and accuracy"))}
                        if(languages.none(state::canTestRecognition))Note(tr("Для сравнения нужны две совместимые скачанные модели.","Two compatible downloaded models are required for comparison."))
                    }
                    languages.forEach { lang ->
                        state.savedCalibration(lang)?.let { result ->
                            val name=result.winner?.let { id->state.packages.catalog.firstOrNull { it.id==id }?.title ?: id }
                                ?: tr("Ни одна модель не прошла проверку качества.","No model passed the quality check.")
                            SettingRow(languageName(lang),name)
                        }
                    }
                    state.calibrationMessage?.let { Note(it) }
                }
            }
            if(state.calibrating)return@Column
            ChatPlanSettings(state,setup=true)
            if(state.planEnabled && !started) {
                TextButton(onClick={
                    applyDraft()
                    done()
                },enabled=!state.busy && setup.pairs.isNotEmpty()) { Text(tr("Продолжить без скачивания моделей")) }
            }
            Note(tr("Выберите языки. Общие модели скачиваются один раз, остальные можно добавить позже."))
            SetupPrimaryLanguage(setup.primaryId, !started, state.planEnabled) { setup = setup.selectPrimary(it) }
            if (prepareCurrentPair && scope != setup) {
                Note(tr("Скачать модели для перевода") + " · " + languageName(pairSource) + " → " + languageName(state.target))
            }
            if(setup.recognition && !started)FluidRecommendation(state,"setup",setup.languages.toSet(),recognizer=="automatic")
            ToggleRow(tr("Перевод в обе стороны"),state.twoWay,enabled=!started && !state.busy,tag="setup.twoWay",action=state::changeTwoWay)
            val compact = setup.recognition && state.compactRecognition(recognizer)
            @Composable fun languages(primary: Boolean, modifier: Modifier) {
                SetupLanguageColumn(primary, setup, !started, compact, state.planEnabled, modifier,
                    if (primary) primaryQuery else targetQuery) { setup = it }
            }
            if (stackSettingsLabels()) {
                languages(true, Modifier.fillMaxWidth())
                languages(false, Modifier.fillMaxWidth())
            } else Row(horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                languages(true, Modifier.weight(1f))
                languages(false, Modifier.weight(1f))
            }
            ToggleRow(tr("Распознавание речи"),setup.recognition,enabled=!started,tag="setup.recognition") { setup=setup.copy(recognition=it) }
            if (setup.recognition && !started) {
                val choices = mutableListOf("automatic" to tr("Авто"),
                    "tinyasr" to "TinyASR",
                    "classic" to tr("Для каждого языка"),
                    "whisper" to "Whisper")
                if (state.systemRecognitionAvailable || recognizer == "system") {
                    choices += "system" to tr("Android — на устройстве", "Android — on device")
                }
                state.packages.catalog.firstOrNull { it.id == recognizer }?.let { choices += it.id to it.title }
                MenuSetting(tr("Модель распознавания"), recognizer, choices, "setup.recognition.picker") { recognizer = it }
                Note(tr("«Авто» использует результаты проверки в быстрой настройке или проверенные правила совместимости. Проверки не запускаются во время перевода. Ручной выбор сохраняется.","Auto uses Quick Setup test results or validated compatibility rules. Tests never start during translation. Manual choices remain unchanged."))
                if(state.twoWay && plan.packages.none { it.backend=="whisper" })Note(tr("Автонаправление для речи доступно с Whisper."))
                if (plan.packages.any { it.backend == "tinyasr" }) {
                    Note(tr("Для нескольких языков может хватить одного пакета tinyasr. Для остальных языков мастер добавит другие модели."))
                }
            }
            ToggleRow(tr("Озвучивание перевода"),setup.speech,enabled=!started,tag="setup.speech") { setup=setup.copy(speech=it) }
            Group(tr("Нужные модели")) {
                plan.packages.forEach { pack -> SettingRow(if(pack.category==PackageCategory.TRANSLATION)tr("Перевод")+" · "+tr(pack.title) else tr(pack.title),bytes(pack.downloadBytes)) }
                if(state.onlineVoice) Note(tr("Речь распознаётся на устройстве. В ChatGPT отправляется только текст."))
                else if(plan.packages.any { it.backend=="vox" }) {
                    Note(tr("VoxNexus встроен в приложение. Проверяйте имена, числа и даты."))
                    if(plan.packages.any { it.backend=="index" })
                        Note(tr("Для поддерживаемых пар Kat выбирает VoxNexus. Для остальных нужен Index 9B или онлайн-перевод через ChatGPT."))
                }
                else if(selectedTranslation==AUTO_TRANSLATION) Note(tr("Index 9B поддерживает 150 языков."))
                else Note(when(selectedTranslation) {
                    "index" -> tr("Одна модель Index 9B для 150 языков. Для работы требуется больше памяти.")
                    "vox" -> tr("VoxNexus встроен в приложение. Проверяйте имена, числа и даты.")
                    else -> tr("Авто")
                })
                if (!state.onlineVoice && plan.packages.any { it.backend=="index" }) {
                    if (!state.strongDevice) Note(tr("В план входит Index 9B. Для работы модели рекомендуется не менее 12 ГБ оперативной памяти."))
                    if (state.showTechnical) state.estimatedIndexSpeed()?.let { speed ->
                        Note(tr(" (оценка Index 9B: ~%.0f ток/с)".format(speed), " (Index 9B estimate: ~%.0f tokens/s)".format(speed)))
                    }
                }
                if(plan.missingRecognition.isNotEmpty())Note(tr("Без распознавания: ")+plan.missingRecognition.map { languageName(it) }.joinToString(", "))
                if(plan.missingSpeech.isNotEmpty())Note(tr("Без озвучки: ")+plan.missingSpeech.map { languageName(it) }.joinToString(", "))
            }
            if(selectedTranslation!=AUTO_TRANSLATION)Note(if(selectedTranslation=="index")tr("RAM телефона: от 12 ГБ (ориентир)") else tr("Меньше расход памяти, чем у моделей 4B–9B"))
            Note(tr("Можно свернуть приложение. Пока идёт загрузка, не смахивайте его из списка недавних."))
            DownloadNotificationOption()
            if(started)Text(when { progress.busy -> tr("Скачиваю выбранные пакеты…");progress.ready -> tr("Пакеты для перевода готовы");else -> tr("Загрузка не завершена. Проверьте подключение и продолжите скачивание.") },color=if(progress.ready)KatAccent else Muted)
            ErrorText(state)
        }
        // Leave space for search matches above the keyboard. Selecting a row clears focus.
        val searching = WindowInsets.ime.getBottom(LocalDensity.current) > 0
        if(!state.probing && !state.calibrating && (started || !searching))Column(Modifier.fillMaxWidth().background(Grouped)) {
            HorizontalDivider(color=Muted.copy(alpha=.35f))
            Column(Modifier.fillMaxWidth().padding(16.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)) {
                if(started)CatProgress(progress.fraction)
                // Everything for this plan is installed and no download was started: Download is inactive.
                val alreadyInstalled=restored && !started && progress.ready
                val maximum = remember(plan.ids, restored, states) {
                    if (restored && !progress.busy && !progress.ready) state.packages.maximumDownloadBytes(plan.ids) else 0L
                }
                Text(if(!restored)tr("Проверяю модели…") else if(alreadyInstalled)tr("Всё нужное уже скачано","Everything needed is already downloaded")
                    else if(maximum > 0 && maximum != progress.remainingBytes)tr("Будет скачано до ", "Download up to ")+bytes(maximum)
                    else tr("Осталось скачать: ")+bytes(progress.remainingBytes)+" · "+tr("всего: ","total: ")+bytes(progress.totalBytes),modifier=Modifier.testTag("setup.bytes"))
                Note(tr("Уже установленные файлы не скачиваются повторно."))
                if(progress.busy)TextButton(contentPadding=GroupActionPadding,onClick={plan.ids.forEach(state.packages::pause)}) { Text(tr("Приостановить скачивание")) }
                else if(alreadyInstalled)FlowRow(horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    Pill(tr("Скачать"),"setup.download",false) {}
                    Pill(tr("Готово"),"setup.done",plan.isValid && !state.busy && !state.probing) {
                        applyDraft()
                        done()
                    }
                }
                else if(started && progress.ready)Pill(tr("Готово"),"setup.download",plan.isValid && restored && !state.busy && !state.probing,done)
                else FlowRow(horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                    SetupDownloadButton(download, plan.ids, maximum, plan.isValid && restored && !state.busy && !state.probing)
                    if (!started && setup.primaryId != state.languageSetup.primaryId) {
                        TextButton(onClick={ applyDraft(); done() }, enabled=!state.busy && setup.pairs.isNotEmpty(),
                            modifier=Modifier.testTag("setup.save")) { Text(tr("Сохранить")) }
                    }
                }
            }
        }
    }
}
@Composable internal fun SetupDownloadButton(download: PackageDownloadRequest, ids: List<String>, maximum: Long, enabled: Boolean) {
    Pill(tr("Скачать"), "setup.download", enabled, download.reviewed(ids, maximum))
}

@Composable private fun SetupPrimaryLanguage(current: String, enabled: Boolean, online: Boolean, choose: (String) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(enabled = enabled, role = Role.Button) {
        focus.clearFocus()
        expanded = !expanded
    }.testTag("setup.main"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        SettingLabel(tr("Основной язык"), languageName(current), Modifier.widthIn(max = 160.dp))
        if (enabled) KatIcon(if (expanded) "close" else "next", Muted, Modifier.size(16.dp))
    }
    if (expanded && enabled) {
        var query by rememberSaveable { mutableStateOf("") }
        val language = LocalUiLanguage.current
        val index = remember(online, language) { LanguagePickerIndexCache.index(TranslationLanguages.choices(online), language) }
        val matches = remember(index, query) { index.rankedMatches(query) }
        val results = rememberLazyListState()
        val keyboard = WindowInsets.ime.getBottom(LocalDensity.current)
        val reveal = remember { BringIntoViewRequester() }
        LanguageSearchField(query, "setup.main.search") {
            query = it
            // SetupViewport may compose during measurement. Schedule the new
            // first row for the next layout instead of forcing a nested pass.
            results.requestScrollToItem(0)
        }
        LaunchedEffect(query, keyboard) {
            if (query.isNotBlank()) {
                withFrameNanos { }
                reveal.bringIntoView()
            }
        }
        LazyColumn(Modifier.fillMaxWidth().height(192.dp).bringIntoViewRequester(reveal), state = results) {
            items(matches, key = { it.id }) { row ->
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(row.id == current, role = Role.RadioButton, onClick = {
                    focus.clearFocus()
                    choose(row.id)
                    expanded = false
                }).testTag("setup.main." + row.id), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    LanguageFlag(row.id, "setup.main." + row.id + ".flag")
                    Text(row.title, modifier = Modifier.weight(1f))
                    if (row.id == current) KatIcon("check")
                }
            }
        }
    }
}

@Composable private fun SetupLanguageColumn(primary:Boolean,setup:PackageLanguageSetup,enabled:Boolean,compact:Boolean,online:Boolean,modifier:Modifier,search:MutableState<String>,change:(PackageLanguageSetup)->Unit) {
    var query by search
    var focused by remember { mutableStateOf(false) }
    val results = rememberLazyListState()
    val focus=androidx.compose.ui.platform.LocalFocusManager.current
    val uiLanguage=LocalUiLanguage.current
    Column(modifier,verticalArrangement=Arrangement.spacedBy(8.dp)) {
        Text(if(primary)tr("Мои языки","My languages") else tr("Языки перевода"),fontWeight=FontWeight.SemiBold,fontSize=15.sp)
        BasicTextField(query,{query=it},singleLine=true,enabled=enabled,textStyle=TextStyle(color=Color.White,fontSize=15.sp),modifier=Modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused }.background(Grouped).padding(10.dp).testTag(if(primary)"setup.search.primary" else "setup.search.targets"),decorationBox={inner -> if(query.isEmpty())Text(tr("Поиск языка"),color=Muted,fontSize=14.sp);inner() })
        val index = remember(online, uiLanguage) { LanguagePickerIndexCache.index(TranslationLanguages.choices(online), uiLanguage) }
        val ownLanguages = setup.primaryIds
        val rows = remember(index, query, primary, ownLanguages) {
            index.rankedMatches(query).filter { primary || it.id !in ownLanguages }
        }
        LaunchedEffect(query) {
            if (focused && rows.isNotEmpty()) results.requestScrollToItem(0)
        }
        LazyColumn(Modifier.height(230.dp), state = results) {
            items(rows,key={it.id}) { language ->
                val selected=if(primary)language.id in setup.primaryIds else language.id in setup.targetIds
                // The text field can sit directly above the keyboard with its matches still offscreen.
                val reveal = if (focused && query.isNotBlank() && language.id == rows.first().id) {
                    val first = remember { BringIntoViewRequester() }
                    val keyboard = WindowInsets.ime.getBottom(LocalDensity.current)
                    LaunchedEffect(query, keyboard) { first.bringIntoView() }
                    Modifier.bringIntoViewRequester(first)
                } else Modifier
                Row(reveal.fillMaxWidth().heightIn(min=44.dp).clickable(enabled=enabled && (!primary || language.id != setup.primaryId)) {
                    focus.clearFocus()
                    change(if(primary) setup.toggleOwn(language.id)
                           else setup.copy(targetIds=if(selected)setup.targetIds-language.id else setup.targetIds+language.id))
                }.testTag((if(primary)"setup.primary." else "setup.target.")+language.id),
                    verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                    LanguageFlag(language.id,(if(primary)"setup.primary." else "setup.target.")+language.id+".flag")
                    Column(Modifier.weight(1f)) {
                        Text(language.title,fontSize=14.sp)
                        if (primary && language.id == setup.primaryId) Text(tr("Основной язык"), color=KatAccent, fontSize=11.sp)
                        if (compact && TinySpeechPack.entries.any { language.id in it.languages }) {
                            Text("tinyasr",color=KatAccent,fontSize=11.sp,modifier=Modifier.testTag("setup.tinyasr."+language.id))
                        }
                    }
                    if(selected)Text("✓",color=KatAccent)
                }
                HorizontalDivider(color=Grouped)
            }
        }
    }
}
@Composable internal fun ModelDetailsSheet(state:TranslatorState,id:String,navigate:(String)->Unit) {
    val pack=state.packages.catalog.firstOrNull { it.id==id } ?: return
    val context=LocalContext.current
    val info=remember { android.app.ActivityManager.MemoryInfo().also { context.getSystemService(android.app.ActivityManager::class.java).getMemoryInfo(it) } }
    LazyColumn(Modifier.fillMaxSize().testTag("model.details.list"),contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(20.dp)) {
        item { Group(tr("На этом устройстве")) {
            SettingRow(tr("Всего RAM"),bytes(info.totalMem))
            if (pack.backend in PackageCatalog.INDEX_MODELS) {
                Note(tr("Одна модель Index 9B для 150 языков. Для работы требуется больше памяти."))
            }
            if(pack.backend=="vox") {
                Note(tr("VoxNexus встроен в приложение. Проверяйте имена, числа и даты."))
                Note(pack.license)
            } else {
            Note(tr("Более длинный текст, другие приложения и одновременная работа с речью могут увеличить нагрузку. Качество оценивайте на нужных вам языках.","Longer text, other apps and speech processing can increase memory use. Assess quality in the languages you need."))
            }
        } }
        item { Group(tr("Языки и качество")) {
            Row(Modifier.fillMaxWidth().clickable { navigate("modelLanguages:${pack.id}") }.padding(vertical=12.dp).testTag("model.languages.open"),verticalAlignment=Alignment.CenterVertically) {
                Text(tr("Доступные языки"),modifier=Modifier.weight(1f));Text(pack.languages.size.toString(),color=Muted);Text("  ›",color=Muted)
            }
            if(pack.backend=="index")Note(tr("Заявлено авторами: ")+tr("150 языков"))
            Note(tr("Качество зависит от языка и текста. Число языков само по себе не означает лучший перевод."))
            Note(tr("Список зависит от выбранной модели. Для речи нужны отдельные модели распознавания и голоса; для камеры — распознавание текста.","The list depends on the selected model. Speech needs separate recognition and voice models; the camera needs text recognition."))
            if(pack.sourceURL.isNotBlank())TextButton(contentPadding=GroupActionPadding,onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(pack.sourceURL)))}) { Text(tr("Источник: описание модели")) }
        } }
        item { Group(tr("Память и скачивание")) {
            Note(when(pack.backend) { "vox" -> tr("Меньше расход памяти, чем у моделей 4B–9B");else -> tr("RAM телефона: от 12 ГБ (ориентир)") })
            SettingRow(tr("Файл модели"),bytes(pack.downloadBytes))
            Note(tr("Размер файла — место в хранилище, а не расход RAM. При работе нужна дополнительная память для перевода, распознавания и озвучки. Общая RAM телефона не равна лимиту приложения."))
            Note(tr("Рекомендация предварительная: учитывает общий объём RAM и наши проверки, но не гарантирует стабильность при любой нагрузке. На непроверенном устройстве начните с короткой фразы."))
        } }
    }
}
@Composable internal fun ModelLanguagesSheet(state:TranslatorState,id:String) {
    val pack=state.packages.catalog.firstOrNull { it.id==id } ?: return
    var query by rememberSaveable(id) { mutableStateOf("") }
    val uiLanguage = LocalUiLanguage.current
    val index = remember(pack, uiLanguage) {
        LanguagePickerIndexCache.index(IndexLanguages.all.filter { pack.supports(it.id) }, uiLanguage, LanguagePickerIndex.Order.LOCALIZED)
    }
    val matches = remember(index, query) { index.rankedMatches(query) }
    val keyboardVisible = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    val results = rememberLazyListState()
    LaunchedEffect(query) { results.scrollToItem(0) }
    Column(Modifier.fillMaxSize()) {
        LanguageSearchField(query,"model.languages.search",Modifier.padding(horizontal=16.dp)) { query=it }
        LazyColumn(Modifier.weight(1f).testTag("model.languages.list"),state=results,contentPadding=PaddingValues(horizontal=16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
            // Search and results must not be squeezed out by the summary or the IME.
            if (!keyboardVisible && query.isBlank()) item(key = "summary") {
                Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    Text(tr(pack.title),fontSize=KatType.sectionTitle,fontWeight=FontWeight.SemiBold)
                    Text(tr("Языки перевода в приложении: %@", "Translation languages in the app: %@", (index.rows.size)),modifier=Modifier.testTag("model.languages.count"))
                    Note(tr("Распознавание речи, озвучка и перевод изображений могут поддерживать меньше языков."))
                }
            }
            if(matches.isEmpty())item { Note(tr("Язык не найден")) }
            items(matches,key={it.id}) { language ->
                Row(Modifier.fillMaxWidth().padding(vertical=6.dp).testTag("model.languages.row.${language.id}"),verticalAlignment=Alignment.CenterVertically) {
                    Text(language.language.flag,modifier=Modifier.width(42.dp),fontSize=23.sp)
                    val primary = language.title
                    Column {
                        Text(primary, fontSize = KatType.languageRowTitle, modifier = Modifier.testTag("model.languages.row.${language.id}.title"))
                        language.subtitle?.let {
                            Text(it, fontSize = KatType.languageRowSubtitle, color = Muted)
                        }
                    }
                }
            }
        }
    }
}
