package org.openoffline.translator.android

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.core.net.toUri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.selection.selectable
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
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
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
@Composable internal fun rememberPackageDownload(state:TranslatorState,afterStart:()->Unit={}):(List<String>)->Unit {
    val context=LocalContext.current
    val latestAfterStart by rememberUpdatedState(afterStart)
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    var pending by rememberSaveable { mutableStateOf<List<String>>(emptyList()) }
    var confirm by remember { mutableStateOf<List<String>>(emptyList()) }
    var allowCellular by remember { mutableStateOf(state.allowCellular) }
    var network by remember { mutableStateOf(DownloadAccess.networkState(context)) }
    LaunchedEffect(confirm) { while(confirm.isNotEmpty()) { network=DownloadAccess.networkState(context);kotlinx.coroutines.delay(500) } }
    fun visible()=lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)
    val permission=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        val ids=pending;pending=emptyList();if(ids.isNotEmpty())state.startPackages(ids,::visible) { latestAfterStart() }
    }
    fun start(ids:List<String>) {
        if(android.os.Build.VERSION.SDK_INT>=33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) { pending=ids;permission.launch(Manifest.permission.POST_NOTIFICATIONS) }
        else state.startPackages(ids,::visible) { latestAfterStart() }
    }
    if(confirm.isNotEmpty())AlertDialog(
        onDismissRequest={confirm=emptyList()},title={Text(if(network==DownloadNetworkState.OFFLINE || network==DownloadNetworkState.UNKNOWN)tr("Нет подключения к интернету") else tr("Загрузка без обычного Wi-Fi"))},
        text={Column(verticalArrangement=Arrangement.spacedBy(12.dp)) {
            Text(tr("Будет скачано до ","Download up to ")+bytes(state.packages.maximumDownloadBytes(confirm)),modifier=Modifier.testTag("download.confirm.bytes"))
            Note(if(network==DownloadNetworkState.OFFLINE || network==DownloadNetworkState.UNKNOWN)tr("Подключитесь к Wi-Fi или включите мобильный интернет. Одного разрешения в приложении недостаточно, если сети нет.") else tr("Подключение может использовать мобильный трафик. Чтобы скачать модели через него, разрешите мобильный интернет."))
            ToggleRow(tr("Разрешить мобильный интернет"),allowCellular,tag="download.confirm.cellular") { allowCellular=it }
            Note(tr("Установленные пакеты не скачиваются повторно. При продолжении прерванной загрузки может потребоваться скачать файл заново."))
        }},
        confirmButton={TextButton(onClick={val ids=confirm;confirm=emptyList();state.changeAllowCellular(allowCellular);start(ids)},enabled=network.canDownload(allowCellular),modifier=Modifier.testTag("download.confirm.start")) { Text(tr("Скачать")) }},
        dismissButton={TextButton(onClick={confirm=emptyList()}) { Text(tr("Отмена","Cancel")) }}
    )
    return { ids ->
        if(ids.isEmpty())latestAfterStart()
        else if(state.packages.maximumDownloadBytes(ids)>0 && DownloadAccess.networkState(context).requiresConfirmation) { network=DownloadAccess.networkState(context);allowCellular=state.allowCellular;confirm=ids } else start(ids)
    }
}
@Composable private fun rememberDownload(state:TranslatorState)=rememberPackageDownload(state)
@Composable internal fun ModelsSheet(state:TranslatorState, showRecognition:Boolean, navigate:(String)->Unit) {
    val context=LocalContext.current
    val states by state.packages.states.collectAsState()
    val restored by state.packages.restored.collectAsState()
    val download=rememberDownload(state)
    val plan=state.setupPlan(state.languageSetup.withActivePair(state.source,state.target));val progress=plan.summary(states)
    val catalog=state.packages.catalog
    // The recognition settings link shows just the speech packages, with the same actions.
    val speech = listOf("tinyasr", "whisper", "gigaam", "parakeet", "coreml").flatMap { backend ->
        catalog.filter { it.backend == backend }
    }
    LazyColumn(Modifier.fillMaxSize().testTag("models.list"),contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
        if (!showRecognition) {
            item {
                Group("") {
                    TextButton(contentPadding=GroupActionPadding,onClick={navigate("setup")},modifier=Modifier.testTag("models.languageSetup")) { Text(tr("Настроить языки и загрузку")) }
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
                    Note(tr("«Авто» выбирает Whisper на подходящих устройствах и tinyasr для экономии памяти. Ручной выбор действует во всех режимах."))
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
@Composable private fun PackagePanel(state:TranslatorState,pack:OfflinePackage,status:PackageStatus?,download:(List<String>)->Unit,voiceLanguage:String?=null) {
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
        if(voiceLanguage!=null)Text(tr(pack.title),fontWeight=FontWeight.SemiBold)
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
            else TextButton(contentPadding=GroupActionPadding,onClick={download(listOf(pack.id))},enabled=restored && !state.busy,modifier=Modifier.testTag(if(voiceLanguage!=null)"voices.download.${pack.id}" else "models.download.${pack.id}")) { Text(if(status?.phase==PackagePhase.PAUSED)tr("Продолжить скачивание") else if(voiceLanguage!=null)tr("Скачать голос") else tr("Скачать")) }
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
    val download=rememberDownload(state);val plan=state.voiceDownloadPlan();val progress=plan.summary(states)
    val voices=state.packages.catalog.filter { it.category==PackageCategory.VOICE }
    // Voice coverage is independent of translation; Balinese remains a standalone voice.
    val languages=(IndexLanguages.all.map { it.id }+voices.flatMap { it.languages }).distinct().filter { language -> voices.any { it.supports(language) } }
    val scroll=rememberLazyListState()
    LaunchedEffect(initialLanguage,languages) { languages.indexOfFirst { it==initialLanguage }.takeIf { it>=0 }?.let { scroll.scrollToItem(it+1) } }
    LazyColumn(Modifier.fillMaxSize().testTag("voices.list"),state=scroll,contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(24.dp)) {
        item { Group(tr("Все языки")) {
            val ready=languages.count { lang -> val selected=voices.firstOrNull { it.id==state.selectedVoice(lang) && it.supports(lang) } ?: voices.first { it.supports(lang) };states[selected.id]?.phase==PackagePhase.INSTALLED }
            Text(tr("Готово языков: %@ из %@", "Languages ready: %@ of %@", (ready), (languages.size)),modifier=Modifier.testTag("voices.coverage"))
            if(progress.busy) { CatProgress(progress.fraction);Note(bytes(progress.receivedBytes)+tr(" из ")+bytes(progress.totalBytes));TextButton(contentPadding=GroupActionPadding,onClick={plan.ids.forEach(state.packages::pause)}) { Text(tr("Приостановить скачивание голосов")) } }
            else if(!progress.ready) { TextButton(contentPadding=GroupActionPadding,onClick={download(plan.ids)},enabled=restored,modifier=Modifier.testTag("voices.downloadAll")) { Text(tr("Скачать недостающие голоса")) };Note(bytes(progress.remainingBytes)) }
            SettingsHelp("voices") {
                Note(tr("Образцы доступны до скачивания и смены голоса."))
                Note(tr("Supertonic и OmniVoice — общие пакеты для нескольких языков. Остальные голоса скачиваются отдельно. Ваш выбор голоса сохраняется."))
            }
            ErrorText(state)
        } }
        items(languages,key={it}) { language -> Group(if(language=="ban")tr("Балийский","Balinese") else IndexLanguages.byId[language]?.let { state.languageName(it.id) } ?: language) { voices.filter { it.supports(language) }.forEach { PackagePanel(state,it,states[it.id],download,language) } } }
        item { Note(tr("Голос скачивается только по нажатию. Образец создан этой же моделью заранее; время синтеза на вашем телефоне измеряется отдельно.")) }
    }
}
@Composable internal fun OcrModelsSheet(state:TranslatorState) {
    val states by state.packages.states.collectAsState();val download=rememberDownload(state)
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(24.dp)) {
        item { Group("Google ML Kit") {
            SettingRow(tr("Распознавание", "Text recognition"),tr("Встроено · без интернета", "Built in · offline"))
            Note(tr("Для поддерживаемых языков используется автоматически: латиница, китайский, японский, корейский и деванагари. Отдельная загрузка не нужна.", "Used automatically for supported languages: Latin, Chinese, Japanese, Korean and Devanagari. No additional download needed."))
            Note(tr("Русский — PP-OCR. Установите русский пакет и быстрый поиск текста mobile. Движок выбирается по исходному языку.", "Russian uses PP-OCR. Install the Russian pack and fast mobile text detector. The source language selects the engine."))
        } }
        items(state.packages.catalog.filter { it.category==PackageCategory.OCR },key={it.id}) { PackagePanel(state,it,states[it.id],download) }
    }
}
@Composable private fun DeviceCheck(state: TranslatorState, plan: PackageSetupPlan, started: Boolean) {
    val running=state.probing || state.deviceClass==null
    var inspect by rememberSaveable { mutableIntStateOf(-1) }
    val step=state.deviceStage.ordinal
    val names=listOf(tr("Память"),tr("Перевод"),tr("Речь"))
    val details=listOf(tr("Скорость чтения и объём памяти помогают подобрать размер модели."),
        tr("Оцениваю скорость перевода. Модель подбирается для каждой пары языков."),
        tr("По скорости обработки речи выбираю между Whisper и TinyASR. Ручной выбор сохраняется."))
    val actions=listOf(tr("Проверяю, сколько памяти доступно и как быстро устройство читает данные."),
        tr("Проверяю, с какой скоростью устройство сможет переводить без интернета."),
        tr("Сравниваю нагрузку при распознавании речи. Микрофон не используется."))
    Group("") {
        Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(9.dp)) {
            Canvas(Modifier.size(20.dp)) {
                val u=size.minDimension/20f
                drawCircle(KatAccent,5.4f*u,Offset(10f*u,13f*u))
                for(i in 0..3)drawCircle(KatAccent,2.1f*u,Offset((2.5f+i*5)*u,if(i==1||i==2)3.5f*u else 7f*u))
            }
            Text(if(running)tr("Подбираю модели") else tr("Проверка устройства"),fontSize=17.sp,fontWeight=FontWeight.SemiBold,modifier=Modifier.weight(1f))
            if(running)Text("${step+1} / 3",fontSize=14.sp,color=Muted)
            else TextButton(contentPadding=GroupActionPadding,onClick={ inspect=-1;state.runDeviceProbe() },
                enabled=!started && !state.busy && !state.chatBusy,modifier=Modifier.testTag("setup.probe")) {
                Text(tr("Проверить снова"),fontSize=13.sp)
            }
        }
        Row(horizontalArrangement=Arrangement.spacedBy(6.dp)) {
            names.forEachIndexed { index,name ->
                val current=running && index==step
                val measured=when(index) {
                    0 -> state.deviceBandwidth>0
                    1 -> state.deviceGpuGbps>0
                    else -> state.deviceProjectionGflops>=0
                }
                val done=if(running)index<step else measured
                Column(Modifier.weight(1f).clickable { inspect=if(inspect==index)-1 else index }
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
                        Text(name,fontSize=13.sp,textAlign=TextAlign.Center)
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
            if(state.probeIncomplete)Note(tr("Не все проверки завершились. Можно повторить их позже."))
            if(inspect>=0 && state.showTechnical) {
                val values=listOf(state.deviceBandwidth,state.deviceGpuGbps,state.deviceProjectionGflops)
                val unit=if(inspect==2)"GFLOP/s" else "GB/s"
                if(values[inspect]>=0)Note(names[inspect]+" · %.1f ".format(values[inspect])+unit)
            }
        }
    }
}

@Composable internal fun LanguageSetupSheet(state:TranslatorState,done:()->Unit) {
    var setup by rememberSaveable(stateSaver=androidx.compose.runtime.saveable.listSaver(save={listOf(it.primaryId,it.targetIds.joinToString(","),it.recognition,it.speech,it.extraPrimaryIds.joinToString(","))},restore={PackageLanguageSetup(it[0] as String,(it[1] as String).split(",").filter { id -> id.isNotEmpty() },it[2] as Boolean,it[3] as Boolean,(it[4] as String).split(",").filter { id -> id.isNotEmpty() })})) { mutableStateOf(state.languageSetup) }
    var started by rememberSaveable { mutableStateOf(false) }
    val states by state.packages.states.collectAsState();val restored by state.packages.restored.collectAsState()
    // Auto assembles translation by device class; an explicit choice is downloaded as selected.
    val selectedTranslation=state.translationModel
    var recognizer by rememberSaveable { mutableStateOf(state.setupRecognizer) }
    val plan = state.setupPlan(setup, recognizer)
    val progress=plan.summary(states)
    val download=rememberPackageDownload(state) {
        state.applyLanguageSetup(setup, recognizer);state.chooseLanguage(setup.primaryId,true)
        setup.targetIds.firstOrNull { it!=setup.primaryId }?.let { state.chooseLanguage(it,false) }
        started=true
    }
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp),verticalArrangement=Arrangement.spacedBy(20.dp)) {
            DeviceCheck(state,plan,started)
            if(state.probing || state.deviceClass==null)return@Column
            ChatPlanSettings(state,setup=true)
            if(state.planEnabled && !started) {
                TextButton(onClick={
                    state.applyLanguageSetup(setup, recognizer)
                    state.chooseLanguage(setup.primaryId,true)
                    setup.targetIds.firstOrNull { it!=setup.primaryId }?.let { state.chooseLanguage(it,false) }
                    done()
                },enabled=!state.busy && setup.pairs.isNotEmpty()) { Text(tr("Продолжить без скачивания моделей")) }
            }
            Note(tr("Выберите языки. Общие модели скачиваются один раз, остальные можно добавить позже."))
            ToggleRow(tr("Перевод в обе стороны"),state.twoWay,enabled=!started && !state.busy,tag="setup.twoWay",action=state::changeTwoWay)
            Row(horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                val compact = setup.recognition && state.compactRecognition(recognizer)
                SetupLanguageColumn(true,setup,!started,compact,state.planEnabled,Modifier.weight(1f)) { setup=it }
                SetupLanguageColumn(false,setup,!started,compact,state.planEnabled,Modifier.weight(1f)) { setup=it }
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
                Note(tr("«Авто» выбирает Whisper на подходящих устройствах и tinyasr для экономии памяти. Ручной выбор действует во всех режимах."))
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
            Note(tr("Можно свернуть приложение: загрузка продолжится. Разрешите уведомления, чтобы узнать о готовности моделей. Не закрывайте приложение смахиванием из списка недавних."))
            if(started)Text(when { progress.busy -> tr("Скачиваю выбранные пакеты…");progress.ready -> tr("Пакеты для перевода готовы");else -> tr("Загрузка не завершена. Проверьте подключение и продолжите скачивание.") },color=if(progress.ready)KatAccent else Muted)
            ErrorText(state)
        }
        if(!state.probing && state.deviceClass!=null)Column(Modifier.fillMaxWidth().background(Grouped).padding(16.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)) {
            if(started)CatProgress(progress.fraction)
            // Everything for this plan is installed and no download was started: Download is inactive.
            val alreadyInstalled=restored && !started && progress.ready
            Text(if(!restored)tr("Проверяю модели…") else if(alreadyInstalled)tr("Всё нужное уже скачано","Everything needed is already downloaded")
                else tr("Осталось скачать: ")+bytes(progress.remainingBytes)+" · "+tr("всего: ","total: ")+bytes(progress.totalBytes),modifier=Modifier.testTag("setup.bytes"))
            Note(tr("Уже установленные файлы не скачиваются повторно."))
            if(progress.busy)TextButton(contentPadding=GroupActionPadding,onClick={plan.ids.forEach(state.packages::pause)}) { Text(tr("Приостановить скачивание")) }
            else if(alreadyInstalled)Row(horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Pill(tr("Скачать"),"setup.download",false) {}
                Pill(tr("Готово"),"setup.done",plan.isValid && !state.busy && !state.probing) {
                    state.applyLanguageSetup(setup, recognizer);state.chooseLanguage(setup.primaryId,true)
                    setup.targetIds.firstOrNull { it!=setup.primaryId }?.let { state.chooseLanguage(it,false) }
                    done()
                }
            }
            else Pill(if(started && progress.ready)tr("Готово") else tr("Скачать"),"setup.download",plan.isValid && restored && !state.busy && !state.probing) {
                if(started && progress.ready)done()
                else download(plan.ids)
            }
        }
    }
}
@Composable private fun SetupLanguageColumn(primary:Boolean,setup:PackageLanguageSetup,enabled:Boolean,compact:Boolean,online:Boolean,modifier:Modifier,change:(PackageLanguageSetup)->Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    val focus=androidx.compose.ui.platform.LocalFocusManager.current
    val uiLanguage=LocalUiLanguage.current
    Column(modifier,verticalArrangement=Arrangement.spacedBy(8.dp)) {
        Text(if(primary)tr("Мои языки","My languages") else tr("Языки перевода"),fontWeight=FontWeight.SemiBold,fontSize=15.sp)
        BasicTextField(query,{query=it},singleLine=true,enabled=enabled,textStyle=TextStyle(color=Color.White,fontSize=15.sp),modifier=Modifier.fillMaxWidth().background(Grouped).padding(10.dp).testTag(if(primary)"setup.search.primary" else "setup.search.targets"),decorationBox={inner -> if(query.isEmpty())Text(tr("Поиск языка"),color=Muted,fontSize=14.sp);inner() })
        val rows=TranslationLanguages.choices(online).filter { (primary || it.id !in setup.primaryIds) && languageMatches(it,query,uiLanguage) }
        LazyColumn(Modifier.height(230.dp)) {
            items(rows,key={it.id}) { language ->
                val selected=if(primary)language.id in setup.primaryIds else language.id in setup.targetIds
                Row(Modifier.fillMaxWidth().heightIn(min=44.dp).clickable(enabled=enabled) {
                    focus.clearFocus()
                    change(if(primary) {
                        // Several own languages; at least one always stays selected.
                        val own=if(selected)setup.primaryIds-language.id else setup.primaryIds+language.id
                        if(own.isEmpty())setup else setup.copy(primaryId=own.first(),extraPrimaryIds=own.drop(1),targetIds=setup.targetIds-language.id)
                    } else setup.copy(targetIds=if(selected)setup.targetIds-language.id else setup.targetIds+language.id))
                }.testTag((if(primary)"setup.primary." else "setup.target.")+language.id),verticalAlignment=Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(languageName(language.id),fontSize=14.sp)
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
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(20.dp)) {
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
    val locale=java.util.Locale.forLanguageTag(state.uiLanguage)
    val collator=remember(locale) { java.text.Collator.getInstance(locale) }
    val languages=IndexLanguages.all.filter { pack.supports(it.id) }.sortedWith { a,b -> collator.compare(state.languageName(a.id),state.languageName(b.id)) }
    val matches=languages.filter { languageMatches(it,query,state.uiLanguage) }
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.padding(horizontal=16.dp,vertical=12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            Text(tr(pack.title),fontWeight=FontWeight.SemiBold)
            Text(tr("Языки перевода в приложении: %@", "Translation languages in the app: %@", (languages.size)),modifier=Modifier.testTag("model.languages.count"))
            Note(tr("Распознавание речи, озвучка и перевод изображений могут поддерживать меньше языков."))
            BasicTextField(query,{query=it},singleLine=true,textStyle=TextStyle(color=Color.White,fontSize=16.sp),modifier=Modifier.fillMaxWidth().background(Grouped).padding(12.dp).testTag("model.languages.search"),decorationBox={inner -> if(query.isEmpty())Text(tr("Название или код языка"),color=Muted);inner() })
        }
        LazyColumn(Modifier.weight(1f),contentPadding=PaddingValues(horizontal=16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
            if(matches.isEmpty())item { Note(tr("Язык не найден")) }
            items(matches,key={it.id}) { language ->
                Row(Modifier.fillMaxWidth().padding(vertical=6.dp).testTag("model.languages.row.${language.id}"),verticalAlignment=Alignment.CenterVertically) {
                    Text(language.flag,modifier=Modifier.width(42.dp),fontSize=23.sp)
                    Column { Text(languageName(language.id),fontSize=18.sp);Note(nativeLanguageName(language)) }
                }
            }
        }
    }
}
private fun nativeLanguageName(language:org.openoffline.translator.inference.IndexLanguage):String {
    val locale=java.util.Locale.forLanguageTag(language.id)
    return locale.getDisplayLanguage(locale).takeIf { it.isNotBlank() && it!=language.id } ?: language.english
}
private fun languageMatches(language:org.openoffline.translator.inference.IndexLanguage,query:String,uiLanguage:String):Boolean {
    fun normalize(value:String)=java.text.Normalizer.normalize(value,java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}+"),"").lowercase(java.util.Locale.ROOT)
    val match=normalize(query.trim())
    return listOf(language.id,language.russian,language.english,nativeLanguageName(language),UiStrings.languageName(language.id,language.russian,language.english,uiLanguage)).any { normalize(it).contains(match) }
}
