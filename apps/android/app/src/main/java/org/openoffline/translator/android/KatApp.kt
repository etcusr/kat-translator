@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
package org.openoffline.translator.android

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.SurfaceTexture
import android.media.MediaPlayer
import android.net.Uri
import android.view.Surface
import android.view.MotionEvent
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.zIndex
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.RequestDisallowInterceptTouchEvent
import androidx.compose.ui.input.pointer.pointerInteropFilter
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import org.openoffline.translator.android.history.HistorySearch
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.android.packages.*
import org.openoffline.translator.android.updates.AppUpdateBadge
import org.openoffline.translator.android.updates.AppUpdateOffer
import org.openoffline.translator.android.updates.AppUpdateSettings
import java.io.File
import java.text.DateFormat
import java.util.Date

val KatAccent=Color(0xFFC9FA33)
internal val Muted=Color(0xFF8E8E93)
private val Panel=Color(0xFF0D0D0D)
internal val Grouped=Color(0xFF1C1C1E)
// Roles, not a global font override: text editing, flags and compact controls retain their own styles.
internal object KatType {
    val sectionTitle = 17.sp
    val settingsLabel = 16.sp
    val settingsValue = 14.sp
    val languageRowTitle = 17.sp
    val languageRowSubtitle = 13.sp
    val languageSearch = 17.sp
    val note = 13.sp
}
private val LabelStyle=TextStyle(fontSize=17.sp)
private val LocalGroupBackground=compositionLocalOf { Grouped }
internal val LocalUiLanguage=compositionLocalOf { "en" }
@Composable internal fun tr(ru:String,en:String?=null,vararg args:Any?)=UiStrings.text(ru,en,LocalUiLanguage.current,*args)
@Composable internal fun languageName(id:String)=TranslationLanguages.byId[id]?.let { UiStrings.languageName(it.id,it.russian,it.english,LocalUiLanguage.current) } ?: tr("Авто","Auto")
private fun flag(id:String)=languageFlagSymbol(id)
@Composable private fun characterCount(text:String):String {
    if(text.length<=1024)return remember(text) { visibleTextLength(text).toString() }
    // Long translations can update several times per second. Count only the current draft.
    var count by remember(text) { mutableStateOf("…") }
    LaunchedEffect(text) {
        delay(100)
        count=withContext(Dispatchers.Default) { visibleTextLength(text) { ensureActive() }.toString() }
    }
    return count
}
private fun copy(context:Context,text:String) { (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("Kat translator",text)) }
private fun share(context: Context, text: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    val chooser = Intent.createChooser(send, null).apply {
        putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(context, MainActivity::class.java)))
    }
    context.startActivity(chooser)
}
internal fun shareFile(context:Context,file:File,mime:String) {
    val uri=FileProvider.getUriForFile(context,"${context.packageName}.files",file)
    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type=mime;putExtra(Intent.EXTRA_STREAM,uri);clipData=ClipData.newRawUri(file.name,uri);addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) },null))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable fun KatApp(state:TranslatorState, openedWithText:Boolean, keyboardEntry:Boolean=false, onSharedClose:()->Unit={},
    editableSelection:String?=null, replaceSelection:()->Unit={}, keepAwake:(Boolean)->Unit) {
    val restored by state.packages.restored.collectAsState()
    val packageStates by state.packages.states.collectAsState()
    var sheet by rememberSaveable { mutableStateOf(if (keyboardEntry) "settings.keyboard" else "") }
    // A repeat check may release the current model. Keep the results interactive
    // and only warm up the final model once the user leaves the wizard.
    val preparationKey=state.preparationKey
    LaunchedEffect(restored,packageStates,state.automaticLoad,state.memorySaving,preparationKey,state.setupCompleted,state.busy,state.probing,sheet) {
        // Let an Activity result (audio/photo picker, permission) finish first on
        // return; automatic warming must never consume the pending real request.
        if(sheet.isEmpty() && !state.busy) {
            kotlinx.coroutines.delay(350)
            state.tryAutomaticPrepare()
        }
    }
    // Existing foreground-service downloads keep running. Only a verified partial
    // left by an interrupted previously approved unmetered transfer can resume;
    // a new model, paused/cancelled transfer or metered network never starts here.
    LaunchedEffect(restored,state.foregroundActive,preparationKey,state.busy,state.recording,state.probing,sheet) {
        if(restored && state.foregroundActive && sheet.isEmpty() && !state.busy && !state.recording) {
            while(state.hasApprovedResumableDownloads() && state.foregroundActive && !state.busy && !state.recording) {
                state.tryResumeApprovedDownloads()
                kotlinx.coroutines.delay(5000)
            }
        }
    }
    var historyImage by rememberSaveable { mutableStateOf("") }
    var readColumns by rememberSaveable(state.image) { mutableStateOf(false) }
    var sheetStack by rememberSaveable { mutableStateOf<List<String>>(emptyList()) }
    var setupForPair by rememberSaveable { mutableStateOf(false) }
    var confirmation by rememberSaveable { mutableStateOf("") }
    val pageState=rememberSaveableStateHolder()
    // First run: device check, then languages; nothing is downloaded until the user confirms.
    var initialSetupChecked by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(restored) {
        if (restored && !initialSetupChecked && sheet.isEmpty()) {
            initialSetupChecked = true
            // A shared image always opens directly into its preview. Package restoration
            // and the initial language pair may still be settling; do not hide the image.
            // Text system entries keep their existing language setup behavior.
            val showSetup = when {
                state.sharedPhotoEntry -> false
                openedWithText -> !state.planEnabled && state.resolvedPairModel == null
                else -> !state.setupCompleted && state.needsFirstSetup
            }
            if (showSetup) {
                setupForPair = openedWithText
                sheet = "setup"
            }
        }
    }
    var visitedPages by rememberSaveable { mutableStateOf<List<String>>(emptyList()) }
    var retentionDraft by rememberSaveable { mutableStateOf<List<Int>?>(null) }
    val context=LocalContext.current;val focus=LocalFocusManager.current;val keyboard=LocalSoftwareKeyboardController.current
    fun leaveInput() { focus.clearFocus(force=true);keyboard?.hide() }
    fun saveRetention(cleanup:Boolean=true) { retentionDraft?.let { state.setRetention(it[0],it[1],it[2],it[3],it[4],it[5],cleanup) } }
    fun open(value:String) {
        if (value == "setup") setupForPair = sheet.isEmpty()
        if(sheet=="history")state.stopHistoryPlayback();if(value !in visitedPages)visitedPages=visitedPages+value
        if(value=="settings" && retentionDraft==null)retentionDraft=listOf(state.historyCount,state.historyDays,state.audioCount,state.audioDays,state.imageCount,state.imageDays)
        leaveInput();if(sheet.isNotEmpty() && sheet!=value)sheetStack=sheetStack+sheet;sheet=value
    }
    fun closeSheet(back:Boolean=false) {
        leaveInput()
        // Dismissing a manually opened wizard must not consume pending first-run setup.
        if (sheet == "setup" && sheetStack.isEmpty()) state.markSetupCompleted()
        val next=SheetNavigation.close(sheet,sheetStack,back)
        if (keyboardEntry && next.route.isEmpty()) { onSharedClose(); return }
        val previousRoutes=sheetStack+sheet
        val nextRoutes=next.parents+next.route
        if("settings" in previousRoutes && "settings" !in nextRoutes) { saveRetention();retentionDraft=null }
        if("history" in previousRoutes && "history" !in nextRoutes)state.stopHistoryPlayback()
        val removed=if(next.route.isEmpty())visitedPages else previousRoutes.filterNot { it in nextRoutes }
        removed.forEach(pageState::removeState)
        visitedPages=visitedPages.filterNot { it in removed }
        sheet=next.route;sheetStack=next.parents
    }
    // The reader always uses live workspace content. Do not save a second copy of a private draft.
    LaunchedEffect(sheet) {
        if ((sheet == "original" && state.input.isEmpty()) ||
            (sheet == "translation" && state.output.isEmpty())) closeSheet()
    }
    LaunchedEffect(state.busy,state.recording) { keepAwake(state.busy || state.recording) }
    LaunchedEffect(state.mode) { leaveInput() }
    // Warm immutable language names away from the render thread, after the
    // initial screen and only when translation/recording are idle.
    LaunchedEffect(state.uiLanguage, state.planEnabled, restored, state.busy, state.recording) {
        if (restored && !state.busy && !state.recording) {
            val language = state.uiLanguage
            val online = state.planEnabled
            delay(350)
            withContext(Dispatchers.Default) {
                val catalog = TranslationLanguages.choices(online)
                LanguagePickerIndexCache.index(catalog, language, LanguagePickerIndex.Order.DISPLAY).prepareSearch()
                LanguagePickerIndexCache.index(catalog, language).prepareSearch()
            }
        }
    }
    CompositionLocalProvider(LocalUiLanguage provides state.uiLanguage,LocalContentColor provides Color.White) {
    MaterialTheme(colorScheme=darkColorScheme(primary=KatAccent,background=Color.Black,surface=Grouped,onSurface=Color.White,onPrimary=Color.Black),typography=Typography(bodyLarge=LabelStyle,bodyMedium=LabelStyle.copy(fontSize=15.sp))) {
        Surface(Modifier.fillMaxSize().then(if(sheet.isNotEmpty() || state.busy || !restored)Modifier.clearAndSetSemantics {} else Modifier),color=Color.Black) {
            Box(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) {
                if(state.mode=="camera" && state.sharedPhotoEntry) SharedPhotoWorkspace(state,::open,sheet.isEmpty(),onSharedClose)
                else if(state.mode=="camera") CameraWorkspace(state,::open,sheet.isEmpty()) else Column(Modifier.fillMaxSize().then(if(state.busy || sheet.isNotEmpty())Modifier.clearAndSetSemantics {} else Modifier)) {
                    Row(Modifier.fillMaxWidth().heightIn(min=52.dp).padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically) {
                        Text("Kat translator",fontSize=17.sp,fontWeight=FontWeight.SemiBold,modifier=Modifier.weight(1f))
                        Row(Modifier.clip(RoundedCornerShape(26.dp)).background(Color(0xFF202022))) {
                            if(state.showTechnical)GlyphButton("chart",tr("Отчёт и измерения","Diagnostics"),"toolbar.diagnostics",!state.busy && !state.recording) { open("diagnostics") }
                            GlyphButton("history",tr("История переводов"),"toolbar.history",!state.busy && !state.recording) { open("history") }
                            GlyphButton("settings",tr("Настройки"),"toolbar.settings",!state.busy && !state.recording) { open("settings") }
                        }
                    }
                    if (!openedWithText && restored && initialSetupChecked && sheet.isEmpty() &&
                        !state.busy && !state.recording && !state.probing &&
                        WindowInsets.ime.getBottom(LocalDensity.current) == 0) {
                        AppUpdateOffer { open("settings"); open("settings.about") }
                    }
                    ModePicker(state) { leaveInput();if(it=="camera")state.previousMode=state.mode;state.mode=it }
                    QuickPlanSwitch(state,Modifier.padding(horizontal=20.dp))
                    if(state.showTechnical)Text(if(state.planMode==PlanMode.ONLINE)"ChatGPT" else state.translationRuntimeLabel,color=Muted,fontSize=12.sp,modifier=Modifier.align(Alignment.CenterHorizontally).testTag("model.current"))
                    if(state.mode=="text") {
                        // The whole workspace scrolls, including both panels. No nested fixed-height editor traps the result behind IME.
                        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
                            LanguageControls(state,::open)
                            TextPanel(state,true) { open("original") }
                            TextPanel(state,false,pronounce={open("pronunciation")}) { open("translation") }
                            if(editableSelection != null && state.replacementFor(editableSelection) != null) {
                                Pill(tr("Заменить выделение"),"text.replaceSelection",true,replaceSelection)
                            }
                            if(state.planEnabled)Note(state.chatNotice ?: "ChatGPT")
                            PlaybackControls(state);ErrorText(state)
                        }
                        // Measure complete buttons and wrap the row instead of
                        // squeezing Translate into a vertically broken word.
                        FlowRow(Modifier.fillMaxWidth().padding(horizontal=20.dp,vertical=8.dp),
                            horizontalArrangement=Arrangement.spacedBy(8.dp,Alignment.End),
                            verticalArrangement=Arrangement.spacedBy(4.dp)) {
                            if(WindowInsets.ime.getBottom(LocalDensity.current)>0)GlyphButton("keyboard",tr("Скрыть клавиатуру"),"keyboard.hide") { leaveInput() }
                            val ready=state.planEnabled || state.resolvedPairModel!=null
                            Pill(if(ready)tr("Перевести") else tr("Скачать модели"),"text.translate",!state.busy && !state.recording && (state.input.isNotBlank() || !ready)) { leaveInput();if(ready)state.translate() else open("setup") }
                        }
                    } else VoiceWorkspace(state,::open) { original -> open(if(original)"original" else "translation") }
                }
            }
        }
        if(sheet.isNotEmpty()) {
            val title=if(sheet.startsWith(settingsPrefix))sectionTitle(sheet) else when(sheet) { "history"->tr("История переводов");"settings"->tr("Настройки");"models"->if(sheetStack.lastOrNull()=="settings.speech")tr("Модели распознавания") else tr("Модели");"source"->tr("Исходный язык");"target"->tr("Язык перевода");"original"->tr("Оригинал");"translation"->tr("Перевод");"voices"->tr("Голоса");"setup"->tr("Ваши языки");"ocrModels"->tr("Распознавание текста");"downloads"->tr("Загрузки");"cameraText"->tr("Перевод снимка");"pronunciation"->tr("Как произнести");"historyImage"->tr("Изображение с переводом");"privacy"->tr("Конфиденциальность и точность");"licenses"->tr("Определение языка — лицензии");"diagnostics"->tr("Отчёт и измерения","Diagnostics");else->tr("О приложении") }
            BackHandler { closeSheet(back=true) }
            // One app window owns the editor, IME and navigation. No draggable sheet or
            // second window can inherit stale IME insets from the outgoing editor.
            val isReader=sheet=="original" || sheet=="translation"
            val isImageReader=sheet=="historyImage"
            val isSetup=sheet=="setup"
            val largeTitle=sheet.startsWith(settingsPrefix) || sheet in setOf("settings","models","voices","history","ocrModels","downloads") ||
                (isSetup && stackSettingsLabels())
            val isSettingsPage=sheet.startsWith(settingsPrefix) || sheet in setOf("models","voices","ocrModels","downloads")
            val compactNavigation = stackSettingsLabels() && !largeTitle && !isSetup
            val keyboardVisible = WindowInsets.ime.getBottom(LocalDensity.current) > 0
            val separateTitle = compactNavigation && !keyboardVisible
            val sheetTitle = when {
                sheet.startsWith("modelLanguages:") -> tr("Доступные языки")
                sheet.startsWith("voices:") -> tr("Голоса")
                sheet.startsWith("modelInfo:") -> state.packages.catalog.firstOrNull { it.id==sheet.substringAfter(':') }?.title ?: title
                else -> title
            }
            val closeTitle = if(isSetup) tr("Позже") else if(isReader) tr("Свернуть","Close") else tr("Готово")
            val sheetColor=if(sheet=="settings" || isSettingsPage)Color(0xFF1C1C1E) else Color.Black
            BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black.copy(alpha=.55f)),contentAlignment=Alignment.BottomCenter) {
                val fullScreen=isReader || isImageReader || isSetup
                // The rounded surface begins below the opaque status bar. The old
                // inner top padding put these corners behind that bar; moving the
                // surface by the same amount preserves header/content coordinates.
                val sheetTop=if(fullScreen)0.dp else maxOf(maxHeight*.04f,WindowInsets.safeDrawing.asPaddingValues().calculateTopPadding())
                // A sibling shield blocks the workspace, without consuming any child sheet gestures.
                Box(Modifier.matchParentSize().pointerInput(Unit) { detectTapGestures {} })
                Column(Modifier.widthIn(max=860.dp).fillMaxWidth().height(maxHeight-sheetTop).clip(RoundedCornerShape(topStart=24.dp,topEnd=24.dp)).background(sheetColor).windowInsetsPadding(WindowInsets.safeDrawing.only(if(isReader || isImageReader || isSetup)WindowInsetsSides.Horizontal+WindowInsetsSides.Vertical else WindowInsetsSides.Horizontal+WindowInsetsSides.Bottom)).imePadding().testTag("sheet.container").then(if(state.busy)Modifier.clearAndSetSemantics {} else Modifier)) {
                    Column(Modifier.fillMaxWidth().testTag("sheet.header")) {
                        Row(Modifier.fillMaxWidth().padding(start=20.dp,end=16.dp,top=8.dp,bottom=8.dp).heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically) {
                            if(sheetStack.isNotEmpty() && !isReader && !isImageReader) {
                                if (compactNavigation) GlyphButton("back", tr("Назад","Back"), "sheet.back", size=48) { closeSheet(back=true) }
                                else TextButton(onClick={closeSheet(back=true)},modifier=Modifier.testTag("sheet.back")) { Text("‹ "+tr("Назад","Back")) }
                            }
                            if(!largeTitle && !separateTitle)Text(sheetTitle,fontWeight=FontWeight.SemiBold,fontSize=KatType.sectionTitle,modifier=Modifier.weight(1f).testTag("sheet.title"))
                            else Spacer(Modifier.weight(1f))
                            if(isReader)GlyphButton("copy",tr("Скопировать","Copy"),"reader.copy") { copy(context,if(sheet=="original")state.input else state.output) }
                            if (compactNavigation) GlyphButton(if(isReader) "close" else "check", closeTitle, "sheet.close", size=48) { closeSheet(back=sheet=="pronunciation") }
                            else TextButton(onClick={closeSheet(back=sheet=="pronunciation")},modifier=Modifier.clip(CircleShape).background(Color.White.copy(alpha=.07f)).border(1.dp,Color.White.copy(alpha=.1f),CircleShape).testTag("sheet.close"),contentPadding=PaddingValues(horizontal=18.dp,vertical=6.dp)) { Text(closeTitle,fontSize=17.sp) }
                        }
                        if(largeTitle)Text(title,fontSize=when { isSetup -> 18.sp; isSettingsPage -> 26.sp; else -> 34.sp },fontWeight=FontWeight.Bold,modifier=Modifier.padding(start=20.dp,end=20.dp,bottom=12.dp))
                        else if(separateTitle)Text(sheetTitle,fontSize=KatType.sectionTitle,fontWeight=FontWeight.SemiBold,
                            modifier=Modifier.fillMaxWidth().padding(start=20.dp,end=20.dp,bottom=8.dp).testTag("sheet.title"))
                    }
                    HorizontalDivider(color=Grouped)
                    pageState.SaveableStateProvider(sheet) {
                    if(sheet=="source" || sheet=="target")LanguageSheet(state,sheet=="source",{open("voices:$it")}) { closeSheet() }
                    else if(sheet=="models" || sheet=="voices")CompositionLocalProvider(LocalGroupBackground provides Color(0xFF2C2C2E)) {
                        if(sheet=="models") ModelsSheet(state, showRecognition=sheetStack.lastOrNull()=="settings.speech", navigate=::open)
                        else VoiceSettingsSheet(state, null)
                    }
                    else if(sheet.startsWith("voices:"))VoiceSettingsSheet(state,sheet.substringAfter(':'))
                    else if(sheet=="setup")LanguageSetupSheet(state, setupForPair) { state.markSetupCompleted();closeSheet() }
                    else if(sheet=="ocrModels" || sheet=="downloads")CompositionLocalProvider(LocalGroupBackground provides Color(0xFF2C2C2E)) {
                        if(sheet=="ocrModels")OcrModelsSheet(state) else DownloadsSheet(state)
                    }
                    else if(sheet=="historyImage")HistoryImage(state.historyFile(historyImage),Modifier.weight(1f))
                    else if(sheet.startsWith("modelInfo:"))ModelDetailsSheet(state,sheet.substringAfter(':'),::open)
                    else if(sheet.startsWith("modelLanguages:"))ModelLanguagesSheet(state,sheet.substringAfter(':'))
                    else if(sheet=="history")HistorySheet(state,{confirmation=it}) { historyImage=it;open("historyImage") }
                    else Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp),verticalArrangement=Arrangement.spacedBy(24.dp)) {
                        when(sheet) {
                            "original","translation" -> {
                                val content=if(sheet=="original")state.input else state.output
                                SelectionContainer { Text(content,fontSize=22.sp,lineHeight=30.sp,modifier=Modifier.testTag("reader.text")) }
                                if(sheet=="translation" && content.isNotBlank() && !state.busy && !state.recording) PronunciationAction { open("pronunciation") }
                                Text(tr("Символов: %@", "Characters: %@", characterCount(content)),color=Muted,fontSize=12.sp,modifier=Modifier.align(Alignment.End).testTag("reader.count"))
                            }
                            "pronunciation" -> {
                                val original = if(state.mode=="camera") {
                                    val standard=remember(state.ocrBlocks,state.translatedBlocks,state.output) {
                                        photoSheetText(state.ocrBlocks,state.translatedBlocks,state.output)
                                    }
                                    val columns=remember(state.ocrBlocks,state.translatedBlocks,state.output) {
                                        photoColumnText(state.ocrBlocks,state.translatedBlocks,state.output)
                                    }
                                    if(readColumns && columns!=null)columns else standard
                                } else state.output
                                if(original.isNotBlank()) PronunciationContent(original,state.resultTarget,state::stopPlayback)
                            }
                            "settings" -> CompositionLocalProvider(LocalGroupBackground provides Color(0xFF2C2C2E)) { SettingsIndex(state,::open) }
                                "settings.plan","settings.record","settings.speech","settings.keyboard","settings.history","settings.device","settings.about" -> CompositionLocalProvider(LocalGroupBackground provides Color(0xFF2C2C2E)) { SettingsSheet(sheet,state,::open,retentionDraft ?: listOf(state.historyCount,state.historyDays,state.audioCount,state.audioDays,state.imageCount,state.imageDays),{retentionDraft=it;saveRetention(cleanup=false)}) { confirmation="history" } }
                            "privacy" -> Group(tr("Конфиденциальность","Privacy")) {
                                Text(tr("В режиме «Онлайн» Kat распознаёт речь на устройстве и отправляет в ChatGPT только текст реплики. В режимах «Авто» и «Офлайн» голос переводится на устройстве. Озвучка и обработка аудиофайлов всегда локальные."))
                                Text(tr("Разработчик Kat не получает ваши переводы."))
                                Text(tr("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT."))
                                Text(tr("Модели скачиваются со сторонних серверов. Google ML Kit для распознавания текста на фото передаёт Google технические метрики. История, включая исходные записи речи при включённом сохранении аудио, хранится локально. Копирование и отправка используют системный буфер обмена и выбранное приложение.","Models are downloaded from third-party servers. Google ML Kit for image text recognition sends technical metrics to Google. History, including original recordings when audio saving is enabled, is stored locally. Copy and Share use the system clipboard and the app you choose."))
                                TextButton(onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse("https://etcusr.github.io/kat-translator/privacy/")))}) { Text(tr("Полная политика конфиденциальности","Full privacy policy")) }
                                Text("katlabs.dev@gmail.com")
                            }
                            "cameraText" -> {
                                val (standard, columns) = remember(state.ocrBlocks, state.translatedBlocks, state.output) {
                                    photoSheetText(state.ocrBlocks, state.translatedBlocks, state.output) to
                                        photoColumnText(state.ocrBlocks, state.translatedBlocks, state.output)
                                }
                                val sheetText = if (readColumns && columns != null) columns else standard
                                Row { GlyphButton("clear",tr("Очистить перевод снимка"),"camera.clearTranslation") { state.clearCameraText();closeSheet(back=true) };Spacer(Modifier.weight(1f));GlyphButton("copy",tr("Скопировать перевод"),"camera.copyTranslation") { copy(context,sheetText) } }
                                if (columns != null) ToggleRow(tr("Две колонки"), readColumns, tag="camera.readingColumns") {
                                    readColumns = it
                                }
                                if(state.checkAmounts) Note(tr("Сверьте с оригиналом сумму, валюту, вес или время."))
                                SelectionContainer { Text(sheetText,fontSize=17.sp,modifier=Modifier.testTag("camera.translationText")) }
                                if(sheetText.isNotBlank() && !state.busy) PronunciationAction { open("pronunciation") }
                                if(state.showTechnical)state.timing?.let { TimingSummary(it) }
                            }
                            "licenses" -> Group(tr("Определение языка — лицензии")) { Text(tr("Определение языка предоставляется системным TextClassifier Android. Модели и лицензии управляются операционной системой.","Language detection is provided by Android’s system TextClassifier. Its models and licenses are managed by the operating system.")) }
                            "diagnostics" -> Group(tr("Измерения","Measurements")) { SelectionContainer { Text(state.diagnostics()) };TextButton(contentPadding=GroupActionPadding,onClick={share(context,state.diagnostics())}) { Text(tr("Экспортировать отчёт","Export report")) };ToggleRow("MTP",state.mtp,tag="settings.mtp",action=state::changeMtp);TextButton(onClick=state::unload) { Text(tr("Освободить память","Free memory")) } }
                            else -> Group("Kat translator") { Text("Android · Index-Translate 9B · llama.cpp");Text(tr("Локальный перевод текста, речи и изображений. Доступность языков распознавания и озвучки зависит от установленных моделей.","Local translation of text, speech and images. Recognition and speech languages depend on installed models.")) }
                        }
                    }
                    }
                }
            }
        }
        if(restored && state.busy && (state.streamingOutput || (state.mode=="text" && state.provisionalTextPreview!=null)) && sheet.isEmpty() && state.mode!="camera")StreamingBar(state)
        else if(!restored || state.busy && (state.mode!="camera" || sheet.isNotEmpty()))Processing(state,checkingPackages=!restored)
        if(confirmation.isNotEmpty())AlertDialog(onDismissRequest={confirmation=""},title={Text(if(confirmation=="history")tr("Очистить всю историю?") else tr("Удалить запись?","Delete entry?"))},text={Text(tr("Это действие нельзя отменить.","This cannot be undone."))},confirmButton={TextButton(onClick={if(confirmation=="history")state.clearHistory() else state.deleteHistory(confirmation);confirmation=""}) { Text(tr("Удалить"),color=Color(0xFFFF6961)) }},dismissButton={TextButton(onClick={confirmation=""}) { Text(tr("Отменить")) }})
    } }
}
@Composable private fun ModePicker(state:TranslatorState,choose:(String)->Unit) {
    Row(Modifier.padding(horizontal=20.dp,vertical=10.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Color(0xFF232326)).padding(3.dp)) {
        listOf("voice" to tr("Голос"),"text" to tr("Текст"),"camera" to tr("Камера")).forEach { (id,title) ->
            Box(Modifier.weight(1f).heightIn(min=36.dp).clip(RoundedCornerShape(16.dp)).background(if(state.mode==id)Color(0xFF626267) else Color.Transparent).clickable(enabled=!state.busy && !state.recording) { choose(id) }.semantics { selected=state.mode==id;role=Role.Tab }.testTag("mode.$id"),contentAlignment=Alignment.Center) { Text(title,fontSize=14.sp,fontWeight=if(state.mode==id)FontWeight.SemiBold else FontWeight.Normal,modifier=Modifier.padding(vertical=4.dp)) }
        }
    }
}
@Composable private fun AdditionalTranslationOptions(
    tag: String, activeTwoWay: Boolean = false, activeSpeech: Boolean = false,
    activeQuality: Boolean = false, activeTone: TranslationTone? = null,
    content: @Composable () -> Unit
) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val twoWayLabel = tr("Перевод в обе стороны")
    val speechLabel = tr("Автоматически озвучивать")
    val active = listOfNotNull(twoWayLabel.takeIf { activeTwoWay }, speechLabel.takeIf { activeSpeech },
        tr("Более точный перевод").takeIf { activeQuality },
        activeTone?.let { tr("Стиль перевода")+" · "+tr(it.labelKey) })
    val collapsed = tr("Свёрнуто")
    val description = if (expanded) tr("Развёрнуто") else if (active.isEmpty()) collapsed
        else collapsed + " · " + tr("Включено: %@", null, active.joinToString(", "))
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .clickable(role = Role.Button) { expanded = !expanded }
                .semantics { stateDescription = description }.testTag(tag),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(tr("Дополнительно"), fontSize = KatType.settingsLabel, modifier = Modifier.weight(1f))
            if (!expanded && activeTwoWay) KatIcon("swap", KatAccent,
                modifier = Modifier.size(16.dp).clearAndSetSemantics {})
            if (!expanded && activeSpeech) KatIcon("speaker", KatAccent,
                modifier = Modifier.size(16.dp).clearAndSetSemantics {})
            if (!expanded && activeQuality) KatIcon("check", KatAccent,
                modifier = Modifier.size(16.dp).clearAndSetSemantics {})
            if (!expanded && activeTone != null) KatIcon("tone", KatAccent,
                modifier = Modifier.size(16.dp).clearAndSetSemantics {})
            Text(if (expanded) "−" else "+", color = Muted, fontSize = 19.sp,
                modifier = Modifier.clearAndSetSemantics {})
        }
        if (expanded) content()
    }
}
@Composable private fun TranslationTonePicker(state:TranslatorState,tag:String) {
    var expanded by remember { mutableStateOf(false) }
    val enabled = !state.busy && !state.recording && !state.chatBusy
    Box {
        Row(Modifier.fillMaxWidth().heightIn(min=48.dp)
            .clickable(enabled=enabled,role=Role.Button) { expanded=true }.testTag(tag),
            verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            SettingLabel(tr("Стиль перевода"),tr(state.translationTone.labelKey))
            KatIcon("down",Muted,Modifier.size(13.dp).clearAndSetSemantics {})
        }
        DropdownMenu(expanded && enabled,onDismissRequest={expanded=false}) {
            TranslationTone.entries.forEach { tone ->
                DropdownMenuItem(text={Text(tr(tone.labelKey),fontSize=KatType.settingsLabel)},
                    onClick={state.chooseTranslationTone(tone);expanded=false},
                    modifier=Modifier.testTag("$tag.${tone.preferenceValue}"),
                    trailingIcon={if(tone==state.translationTone)KatIcon("check")})
            }
        }
    }
}
@Composable private fun LanguagePairControls(state:TranslatorState,open:(String)->Unit,camera:Boolean=false) {
    val enabled = !state.recording && !state.busy
    val swapSize = if(camera)36 else 44
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val compact=stackSettingsLabels()
        val measure=rememberTextMeasurer()
        val sourceName=languageName(state.currentSource)
        val targetName=languageName(state.target)
        val style=TextStyle(fontSize=14.sp,fontWeight=FontWeight.SemiBold)
        val longest=maxOf(measure.measure(sourceName,style=style,softWrap=false).size.width,
            measure.measure(targetName,style=style,softWrap=false).size.width)
        val width=with(LocalDensity.current) { longest.toDp() }
        // Keep ordinary controls on one row. Give the complete names the word
        // width they need at accessibility sizes; the swap remains a single action.
        val stack=compact && width > (maxWidth-swapSize.dp-20.dp)/2f-24.dp
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(10.dp)) {
            if(stack) {
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)) {
                    LanguageButton(state.currentSource,true,Modifier.fillMaxWidth(),enabled) { open("source") }
                    LanguageButton(state.target,false,Modifier.fillMaxWidth(),enabled) { open("target") }
                }
                GlyphButton("swap",tr("Поменять языки местами"),"language.swap",
                    enabled,size=swapSize) { state.swap() }
            } else {
                LanguageButton(state.currentSource,true,Modifier.weight(1f),enabled) { open("source") }
                GlyphButton("swap",tr("Поменять языки местами"),"language.swap",
                    enabled,size=swapSize) { state.swap() }
                LanguageButton(state.target,false,Modifier.weight(1f),enabled) { open("target") }
            }
        }
    }
}
@Composable private fun LanguageControls(state:TranslatorState,open:(String)->Unit) {
    LanguagePairControls(state,open)
    val quality = state.qualitySwitch
    AdditionalTranslationOptions("translation.additional", activeTwoWay = state.dialog != null,
        activeSpeech = state.automaticSpeech,
        activeQuality = quality.visible && quality.checked,
        activeTone = state.effectiveTranslationTone.takeUnless { it==TranslationTone.NATURAL }) {
        if (state.currentSource != "auto") ToggleRow(tr("Перевод в обе стороны"), state.twoWay,
            enabled = !state.busy && !state.recording, tag = "language.twoWay", action = state::changeTwoWay)
        ToggleRow(tr("Автоматически озвучивать"), state.automaticSpeech,
            tag = "language.automaticSpeech", action = state::changeAutomaticSpeech)
        if(quality.visible) ToggleRow(tr("Более точный перевод"),quality.checked,
            enabled=quality.enabled,tag="translation.highAccuracy",action=state::changeTranslationAccuracy)
        if(state.planMode==PlanMode.ONLINE) TranslationTonePicker(state,"translation.tone")
    }
    if(state.currentSource=="auto" && state.detectedSource!=null)Note(tr("Распознанный язык","Detected language")+": "+languageName(state.detectedSource!!))
}
@Composable private fun LanguageButton(id:String,source:Boolean,modifier:Modifier,enabled:Boolean=true,onClick:()->Unit) {
    val tag=if(source)"language.source" else "language.target"
    val compact=stackSettingsLabels()
    Column(modifier.clip(RoundedCornerShape(12.dp)).background(Panel).clickable(enabled=enabled,onClick=onClick).padding(12.dp).testTag(tag)) {
        val label=if(source)tr("С языка") else tr("На язык")
        if(compact) {
            // Reserve the entire title width for localized words at narrow/large-text sizes.
            // The chosen language flag stays visible in the card's small header.
            Row(Modifier.fillMaxWidth(), verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(5.dp)) {
                Text(label,fontSize=12.sp,color=Muted,modifier=Modifier.weight(1f))
                LanguageFlag(id,"$tag.flag")
            }
        } else Text(label,fontSize=12.sp,color=Muted)
        Spacer(Modifier.height(4.dp))
        Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(5.dp)) {
            if(!compact)LanguageFlag(id,"$tag.flag")
            Text(languageName(id),fontSize=14.sp,fontWeight=FontWeight.SemiBold,color=KatAccent,
                maxLines=if(compact)Int.MAX_VALUE else 1,modifier=Modifier.weight(1f).testTag("$tag.title"))
            if(!compact)KatIcon("down",modifier=Modifier.size(12.dp))
        }
    }
}
@Composable private fun TextPanel(state:TranslatorState,original:Boolean,pronounce:()->Unit={},expand:()->Unit) {
    val content=if(original)state.input else state.output;val suffix=if(original)"source" else "target";val context=LocalContext.current
    val preview=if(!original && state.mode=="text")state.provisionalTextPreview else null
    val displayed=preview ?: content
    val audioPanel=state.mode=="voice"
    val recordedOriginal=original && audioPanel
    val playing=state.isTextPlaying(original)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Panel).padding(14.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
            Text(if(recordedOriginal)tr("Оригинал")+" · "+state.resultSource.uppercase() else if(original)state.resultSource.uppercase() else state.resultTarget.uppercase(),fontSize=12.sp,fontWeight=FontWeight.SemiBold,color=Muted,modifier=Modifier.weight(1f))
            GlyphButton("expand",tr("Показать полностью"),"text.$suffix.expand",content.isNotBlank() && preview==null,40,expand)
            if(!recordedOriginal)PlaybackSpeed(state,"text.$suffix.speed")
            GlyphButton(if(playing)"close" else "speaker",if(playing)tr("Остановить","Stop") else if(recordedOriginal)tr("Прослушать запись","Play recording") else if(original)tr("Озвучить оригинал") else tr("Озвучить перевод"),"text.$suffix.playback",playing || ((if(recordedOriginal)state.hasOriginalAudio else content.isNotBlank()) && !state.busy && !state.recording),40) { state.readText(original) }
            GlyphButton("copy",if(original)tr("Скопировать оригинал") else tr("Скопировать перевод"),"text.copy.$suffix",content.isNotBlank() && preview==null,40) { copy(context,content) }
            GlyphButton("share",if(recordedOriginal)tr("Поделиться записью","Share recording") else if(audioPanel)tr("Поделиться аудио перевода","Share translated audio") else tr("Поделиться текстом","Share text"),"text.share.$suffix",if(audioPanel)(if(original)state.hasOriginalAudio else state.hasTranslatedAudio) && !state.busy && !state.recording else content.isNotBlank() && preview==null,40) {
                if(audioPanel)state.exportAudio(original) { shareFile(context,it,"audio/wav") } else share(context,content)
            }
            // A file can be decoded even when the speech pack needed for a transcript is missing.
            val clearableAudio = recordedOriginal && state.hasOriginalAudio && !state.busy && !state.recording
            GlyphButton("clear", if (original) tr("Очистить оригинал") else tr("Очистить перевод"),
                "text.clear.$suffix", (content.isNotEmpty() || clearableAudio) && preview==null, 40) {
                if (original) state.clear() else state.clearOutput()
            }
        }
        if(preview!=null)Text(tr("Предварительный перевод"),fontSize=12.sp,color=Muted,modifier=Modifier.testTag("text.online.preview"))
        if(!original && state.checkAmounts) Note(tr("Сверьте с оригиналом сумму, валюту, вес или время."))
        val inputLabel=tr("Текст оригинала","Original text")
        if(original && state.mode=="text")BasicTextField(value=state.input,onValueChange={state.input=it},textStyle=LabelStyle.copy(color=Color.White),cursorBrush=SolidColor(KatAccent),modifier=Modifier.fillMaxWidth().heightIn(min=88.dp).testTag("text.source.input").semantics { contentDescription=inputLabel })
        else if(preview!=null)Text(preview,color=Color.White,fontSize=17.sp,modifier=Modifier.fillMaxWidth().heightIn(min=72.dp).testTag("text.translation.text"))
        else SelectionContainer { Text(if(content.isEmpty()) { if(original)tr("Здесь появится распознанный текст","Recognized text will appear here") else tr("Здесь появится перевод") } else content,color=if(content.isEmpty())Muted else Color.White,fontSize=17.sp,modifier=Modifier.fillMaxWidth().heightIn(min=72.dp).testTag(if(original)"voice.original.text" else "text.translation.text")) }
        if(!original && !state.busy && !state.recording && content.isNotBlank()) PronunciationAction(pronounce)
        if(!original && state.showTechnical)state.timing?.let { TimingSummary(it) }
        val characters = characterCount(displayed)
        Text("$characters "+tr("символов","characters"),fontSize=11.sp,color=Muted,modifier=Modifier.align(Alignment.End).testTag("text.$suffix.count"))
    }
}
@Composable private fun VoiceWorkspace(state:TranslatorState,open:(String)->Unit,reader:(Boolean)->Unit) {
    val context=LocalContext.current
    var holding by remember { mutableStateOf(false) };var permissionRequiresHold by remember { mutableStateOf(false) }
    var reverse by remember { mutableStateOf(false) }
    val microphone=rememberRuntimePermission(Manifest.permission.RECORD_AUDIO) { if(!permissionRequiresHold || holding)state.beginRecording(reverse) }
    val audioImport=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { it?.let(state::importAudio) }
    fun begin(requireHold:Boolean=false,other:Boolean=false) { reverse=other;permissionRequiresHold=requireHold;microphone.request() }
    val holdTouchOwner=remember { RequestDisallowInterceptTouchEvent() }
    var heldPointer by remember { mutableIntStateOf(-1) }
    fun endHold(submit:Boolean) {
        if(!holding)return
        holding=false;heldPointer=-1;holdTouchOwner(false)
        if(submit)state.finishRecording() else if(state.recording)state.discardRecording()
    }
    DisposableEffect(state,state.recordingMode) {
        onDispose { endHold(submit=false) }
    }
    Column(Modifier.fillMaxWidth().testTag("voice.workspace").verticalScroll(rememberScrollState()).padding(20.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(16.dp)) {
        LanguageControls(state,open)
        if(state.onlineVoice && !state.consent.transcript) {
            var confirm by remember { mutableStateOf(false) }
            Pill(tr("Разрешить отправку текста речи в ChatGPT"),"voice.consent",!state.busy) { confirm=true }
            if(confirm)PlanConsent(state,PlanMode.ONLINE) { confirm=false }
        } else if(!state.voiceCanStart && !state.recording && !state.busy && (!state.onlineVoice || state.chatConnected)) {
            if(!state.onlineVoice && state.resolvedPairModel==null) {
                Pill(tr("Скачать модели для перевода","Download translation models"),"voice.downloadTranslation",true) { open("setup") }
            } else if(state.missingRecognition.isEmpty() && !state.canRecord(state.cameraSource)) {
                Note(tr("Нет совместимой проверенной модели распознавания. Откройте быструю настройку.","No compatible qualified recognition model. Open Quick Setup."))
                TextButton(onClick={open("setup")},modifier=Modifier.testTag("voice.recognitionSettings")) { Text(tr("Быстрая настройка")) }
            }
        }
        if(state.voiceCanStart && !state.busy && !state.recording && state.twoWay &&
            state.whisperPair==null && !state.canRecord(state.target)) {
            Note(tr("Для обратного направления нет совместимой модели распознавания.","No compatible recognizer for the reverse direction."))
            TextButton(onClick={open("setup")},modifier=Modifier.testTag("voice.reverseSetup")) {Text(tr("Быстрая настройка"))}
        }
        if(state.voiceCanStart || state.recording) {
        val pair=state.manualPair
        val label=if(state.recording)tr("Остановить запись","Stop recording") else tr("Начать запись","Start recording")
        @Composable fun microphoneButton(id:String?) {
        val other=id!=null && id==pair?.second
        val activity = if (state.activeMicrophone(id)) state.microphoneActivity else null
        // In two-button mode the inactive button must stay above the active waveform.
        Column(Modifier.zIndex(if (activity == null) 1f else 0f), horizontalAlignment=Alignment.CenterHorizontally) {
        Box(Modifier.size(if(id==null)144.dp else 92.dp).testTag(if(id==null)"voice.record" else "voice.record.$id")
            .recordingButtonSemantics(if (id == null) label else "$label · ${state.languageName(id)}",
                state.recordingPaused, activity) {
                if (state.recording) state.finishRecording() else begin(other = other)
            }
            .then(if(state.recordingMode=="hold")Modifier.pointerInteropFilter(holdTouchOwner) { event ->
                // Raw Android actions retain CANCEL, which Compose pointer changes can
                // represent as an up. Own the stream so scrolling cannot cancel a hold.
                when(event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        holding=true;heldPointer=event.getPointerId(0)
                        holdTouchOwner(true)
                        begin(true,other)
                    }
                    MotionEvent.ACTION_UP -> endHold(submit=true)
                    MotionEvent.ACTION_POINTER_UP -> if(event.getPointerId(event.actionIndex)==heldPointer)endHold(submit=true)
                    MotionEvent.ACTION_CANCEL -> endHold(submit=false)
                }
                true
            } else Modifier.pointerInput(state.recordingMode,id) {
                detectTapGestures(onTap={ if(state.recording)state.finishRecording() else begin(other=other) })
            }),contentAlignment=Alignment.Center) {
                RecordingButtonFace(state.recording, state.recordingPaused, activity, Modifier.matchParentSize())
            }
        if(id!=null)Text(languageName(id),color=KatAccent,maxLines=2)
        }
        }
        if(pair==null)microphoneButton(null) else Row(horizontalArrangement=Arrangement.spacedBy(24.dp)) {
            if(state.canRecord(pair.first))microphoneButton(pair.first)
            if(state.canRecord(pair.second))microphoneButton(pair.second)
        }
        Text(if(state.recording)"%02d:%02d".format(state.recordingMillis/60000,state.recordingMillis/1000%60) else if(state.recordingMode=="hold")tr("Удерживать для записи") else tr("Нажать для старта / остановки"),fontSize=15.sp,color=Muted)
        }
        if(state.recording) {
            RecordingActions(state.recordingPaused, state::pauseRecording, state::finishRecording, state::discardRecording)
        } else TextButton(onClick={audioImport.launch(arrayOf("audio/*"))},modifier=Modifier.testTag("voice.import")) { Text(tr("Открыть аудиофайл…","Open audio file…")) }
        if(!microphone.granted && microphone.asked)PermissionAccessNotice(tr("Для записи разрешите доступ к микрофону. Аудиофайл можно открыть без него."),microphone,"voice.permission")
        state.recognitionRouteNotice?.let { Text(it,color=Muted,fontSize=13.sp,modifier=Modifier.testTag("voice.recognitionRoute")) }
        state.previewMessage?.let { Note(it) }
        if(state.previewProcessing)Text(tr("Обрабатываю фразу…","Processing phrase…"),color=Muted,modifier=Modifier.testTag("voice.preview.processing"))
        TextPanel(state,false,pronounce={open("pronunciation")}) { reader(false) }
        TextPanel(state,true) { reader(true) }
        state.importedRetrySource?.let { source ->
            TextButton(onClick=state::retryImportedAudio,modifier=Modifier.testTag("voice.retryImportedAudio")) {
                Text(tr("Сменить направление")+" · "+languageName(source),color=KatAccent)
            }
        }
        PlaybackControls(state);ErrorText(state)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun RecordingActions(paused: Boolean, pauseOrResume: () -> Unit, translate: () -> Unit, cancel: () -> Unit) {
    // Reserve the wider label so pausing never moves Translate or Cancel under the finger.
    val pause = tr("Пауза", "Pause")
    val resume = tr("Продолжить", "Resume")
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.labelLarge
    val width = remember(measurer, style, pause, resume) {
        measurer.measure("$pause\n$resume", style).size.width
    }
    val labelWidth = with(LocalDensity.current) { width.toDp() }
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
        TextButton(onClick = pauseOrResume) {
            Text(if (paused) resume else pause, Modifier.widthIn(min = labelWidth), textAlign = TextAlign.Center)
        }
        TextButton(onClick = translate) { Text(tr("Перевести")) }
        TextButton(onClick = cancel) { Text(tr("Отмена", "Cancel")) }
    }
}

@Composable internal fun PlaybackControls(state:TranslatorState) { if(state.playing)Row { TextButton(onClick=state::pausePlayback) { Text(if(state.playbackPaused)tr("Продолжить","Resume") else tr("Пауза","Pause")) };TextButton(onClick=state::stopPlayback) { Text(tr("Остановить","Stop")) };PlaybackSpeed(state,"playback.speed") } }
@Composable private fun PlaybackSpeed(state:TranslatorState,tag:String) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        Row(verticalAlignment=Alignment.CenterVertically) {
            TextButton(onClick=state::cycleSpeed,contentPadding=PaddingValues(0.dp),modifier=Modifier.width(40.dp).testTag(tag)) { Text("×${state.speed}",fontSize=12.sp) }
            GlyphButton("down",tr("Выбрать скорость","Choose speed"),"$tag.choose",size=30) { expanded=true }
        }
        DropdownMenu(expanded,onDismissRequest={expanded=false}) {
            listOf(1f,1.25f,1.5f,2f).forEach { value ->
                DropdownMenuItem(text={Text("×$value")},onClick={state.setPlaybackSpeed(value);expanded=false},modifier=Modifier.testTag("$tag.$value"))
            }
        }
    }
}
@Composable internal fun PermissionAccessNotice(reason:String,gate:RuntimePermissionGate,tag:String) {
    val action=if(gate.settingsRequired)tr("Открыть настройки Android") else tr("Разрешить доступ")
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Panel).padding(12.dp)) {
        Text(reason, color=Color.White, fontSize=15.sp, modifier=Modifier.testTag("$tag.reason"))
        TextButton(
            onClick=gate.allow,
            modifier=Modifier.fillMaxWidth().heightIn(min=48.dp).testTag(tag)
        ) {
            Text(action, color=KatAccent, textAlign=TextAlign.Center, softWrap=true, maxLines=Int.MAX_VALUE, modifier=Modifier.fillMaxWidth())
        }
    }
}
@Composable internal fun ErrorText(state:TranslatorState) {
    state.pendingPair?.let { pair ->
        Note(tr("Выберите исходный язык"))
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            for(id in listOf(pair.first,pair.second)) {
                TextButton(onClick={state.retryDirection(id)},enabled=!state.busy,modifier=Modifier.testTag("retry.$id")) {
                    Text(flag(id)+" "+languageName(id),color=KatAccent)
                }
            }
        }
    }
    if(state.mode=="voice") {
        val states by state.packages.states.collectAsState()
        val restored by state.packages.restored.collectAsState()
        val missing=state.missingRecognition
        if(restored && missing.isNotEmpty()) {
            val download=rememberPackageDownload(state)
            val pack=missing.first()
            RecognitionDownloadNotice(missing.joinToString(" + ") { it.title },states[pack.id] ?: PackageStatus(),!state.busy) {
                download(missing.map { it.id })
            }
        }
    }
    val request=state.missingVoice
    if(request!=null && request.workspace==state.mode && state.selectedVoice(request.language)==request.packageId) {
        val states by state.packages.states.collectAsState()
        val download=rememberPackageDownload(state)
        VoiceDownloadNotice(languageName(request.language),(states[request.packageId] ?: PackageStatus()).let { if(it.phase==PackagePhase.INSTALLED && state.packages.installedPath(request.packageId)==null)PackageStatus() else it },!state.busy) { download(listOf(request.packageId)) }
    }
    state.missingPackage?.takeIf { it.workspace==state.mode }?.let { request ->
        val states by state.packages.states.collectAsState()
        val missing=request.ids.filter { state.packages.installedPath(it)==null }
        if(missing.isNotEmpty()) {
            val download=rememberPackageDownload(state)
            MissingPackageNotice(request.message,state.packages.catalog.firstOrNull { it.id==missing.first() }?.title ?: missing.first(),states[missing.first()] ?: PackageStatus(),!state.busy) { download(missing) }
        }
    }
    state.error?.let { Text(it,color=Color(0xFFFFB65C),fontSize=14.sp,modifier=Modifier.testTag("translation.error")) }
}
/** "Install … in Models" errors download the named package in place and show its progress. */
@Composable internal fun MissingPackageNotice(message:String,title:String,status:PackageStatus,enabled:Boolean=true,download:()->Unit) {
    val action=when {
        status.busy -> tr("Скачиваю %@ · %@%", "Downloading %@ · %@%", (title), ((status.progress*100).toInt()))
        status.phase==PackagePhase.ERROR -> tr("Не удалось скачать %@. Нажмите, чтобы повторить.", "Could not download %@. Tap to retry.", (title))
        else -> tr("Скачать")
    }
    Text(message+"\n"+action,color=KatAccent,fontSize=15.sp,modifier=Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Panel)
        .clickable(enabled=enabled && !status.busy,onClick=download).padding(14.dp).testTag("package.download.notice"))
}
@Composable internal fun RecognitionDownloadNotice(model:String,status:PackageStatus,enabled:Boolean=true,download:()->Unit) {
    val message=when {
        status.busy -> tr("Скачиваю распознавание: %@ · %@%", "Downloading recognition: %@ · %@%", (model), ((status.progress*100).toInt()))
        status.phase==PackagePhase.ERROR -> tr("Не удалось скачать %@. Нажмите, чтобы повторить.", "Could not download %@. Tap to retry.", (model))
        else -> tr("Для выбранного языка нужен %@. Скачать распознавание — нажмите здесь.", "This language requires %@. Download recognition — tap here.", (model))
    }
    Text(message,color=KatAccent,fontSize=15.sp,modifier=Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Panel)
        .clickable(enabled=enabled && !status.busy,onClick=download).padding(14.dp).testTag("recognition.download.notice"))
}
@Composable internal fun VoiceDownloadNotice(language:String,status:PackageStatus,enabled:Boolean=true,download:()->Unit) {
    val message=when {
        status.phase==PackagePhase.INSTALLED -> tr("Озвучка для языка «%@» скачана. Нажмите динамик для воспроизведения.", "The %@ voice is downloaded. Tap the speaker to play.", (language))
        status.busy -> tr("Скачиваю озвучку: %@ · %@%", "Downloading %@ voice · %@%", (language), ((status.progress*100).toInt()))
        status.phase==PackagePhase.ERROR -> tr("Не удалось скачать озвучку для языка «%@». Нажмите, чтобы повторить.", "Could not download the %@ voice. Tap to retry.", (language))
        else -> tr("Озвучка для языка «%@» не скачана. Нажмите, чтобы скачать.", "The %@ voice is not downloaded. Tap to download.", (language))
    }
    Text(message,color=KatAccent,fontSize=15.sp,modifier=Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Panel)
        .clickable(enabled=enabled && !status.busy && status.phase!=PackagePhase.INSTALLED,onClick=download).padding(14.dp).testTag("voice.download.notice"))
}
@Composable internal fun GlyphButton(icon:String,label:String,tag:String,enabled:Boolean=true,size:Int=44,action:()->Unit) { Box(Modifier.size(size.dp).clip(CircleShape).clickable(enabled=enabled,role=Role.Button,onClick=action).semantics { contentDescription=label;if(!enabled)disabled() }.testTag(tag),contentAlignment=Alignment.Center) { KatIcon(icon,if(enabled)KatAccent else Muted.copy(alpha=.4f)) } }
@Composable internal fun TimingSummary(timing:ProcessingTiming) {
    val unit=tr(" с"," s")
    fun seconds(value:Double?)=value?.let { "%.2f".format(it)+unit } ?: "—"
    val online=timing.online
    val recognitionLabel=tr("Распознавание","Recognition")+
        timing.recognitionRuntimes.takeIf { it.isNotEmpty() }?.joinToString("/",prefix=" (",postfix=")").orEmpty()+
        ": "+seconds(timing.recognition)
    val summary=if(online!=null) {
        val model=listOfNotNull(online.model,online.reasoningEffort).joinToString(" · ")
        (if(timing.recognitionRuntimes.isNotEmpty()) recognitionLabel+"\n" else "")+
        "ChatGPT · "+model+"\n"+
            tr("Подготовка: %@",null,seconds(online.preparationSeconds))+" · "+tr("Каталог: %@",null,seconds(online.catalogSeconds))+"\n"+
            tr("Первый фрагмент: %@",null,seconds(online.firstTextSeconds))+" · "+tr("Полный ответ: %@",null,seconds(online.responseSeconds))+"\n"+
            (online.completionTailSeconds?.let { tr("После строки завершения: %@",null,seconds(it))+"\n" } ?: "")+
            tr("Разбор ответа: %@",null,seconds(online.decodeSeconds))+" · "+tr("Всего","Total")+": "+seconds(timing.total)
    } else listOf(recognitionLabel,
        tr("Перевод","Translation")+": "+seconds(timing.translation),
        tr("Озвучка","Speech synthesis")+": "+seconds(timing.synthesis),
        tr("Всего","Total")+": "+seconds(timing.total)).joinToString(" · ")
    Text(summary,fontSize=12.sp,color=Muted,modifier=Modifier.testTag("processing.timing"))
}
@Composable internal fun Pill(title:String,tag:String,enabled:Boolean=true,action:()->Unit) { Box(Modifier.heightIn(min=44.dp).clip(CircleShape).background(if(enabled)KatAccent else KatAccent.copy(alpha=.12f)).clickable(enabled=enabled,role=Role.Button,onClick=action).testTag(tag).padding(horizontal=24.dp,vertical=12.dp),contentAlignment=Alignment.Center) { Text(title,color=if(enabled)Color.Black else KatAccent.copy(alpha=.65f),fontSize=17.sp,fontWeight=FontWeight.SemiBold) } }
/** Text actions inside a Group start at the card's text edge, not 12 dp further in. */
internal val GroupActionPadding=PaddingValues(horizontal=0.dp,vertical=8.dp)
/** Short state labels (recommended, selected, ready) share one size. */
@Composable internal fun Status(text:String,color:Color=KatAccent) { Text(text,fontSize=14.sp,color=color) }
@Composable internal fun languageCount(count:Int):String {
    if(LocalUiLanguage.current!="ru")return tr("%@ языков",null,count)
    val word=when { count%100 in 11..14 -> "языков";count%10==1 -> "язык";count%10 in 2..4 -> "языка";else -> "языков" }
    return "$count $word"
}
@Composable internal fun Note(text:String) { Text(text,fontSize=KatType.note,color=Muted,lineHeight=18.sp) }
@Composable internal fun Group(title:String,content:@Composable ColumnScope.()->Unit) { Column(verticalArrangement=Arrangement.spacedBy(8.dp)) { if(title.isNotEmpty())Text(title,fontSize=KatType.sectionTitle,fontWeight=FontWeight.SemiBold,color=Color.White);Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(LocalGroupBackground.current).testTag("ui.group").padding(16.dp),verticalArrangement=Arrangement.spacedBy(14.dp),content=content) } }
// Reserve room for complete words when the window narrows or Android text size increases.
@Composable internal fun stackSettingsLabels() =
    LocalConfiguration.current.screenWidthDp < 380 * LocalDensity.current.fontScale

@Composable internal fun RowScope.SettingLabel(title: String, value: String, valueModifier: Modifier = Modifier) {
    val stack = value.isNotEmpty() && stackSettingsLabels()
    Column(Modifier.weight(1f)) {
        Text(title, fontSize = KatType.settingsLabel)
        if (stack) Text(value, fontSize = KatType.settingsValue, color = Muted)
    }
    if (!stack && value.isNotEmpty()) {
        Text(value, fontSize = KatType.settingsValue, color = Muted, textAlign = TextAlign.End, modifier = valueModifier)
    }
}

@Composable internal fun SettingRow(title:String,value:String="",action:(()->Unit)?=null) {
    Row(Modifier.fillMaxWidth().heightIn(min=34.dp).then(if(action!=null)Modifier.clickable(onClick=action) else Modifier),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
        SettingLabel(title, value)
        if(action!=null)KatIcon("next",Muted,Modifier.size(13.dp))
    }
}
@Composable internal fun ToggleRow(
    title: String,
    value: Boolean,
    enabled: Boolean = true,
    tag: String = "",
    action: (Boolean) -> Unit
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .toggleable(value, enabled = enabled, role = Role.Switch, onValueChange = action)
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(title, fontSize = KatType.settingsLabel, color = if (enabled) Color.White else Muted, modifier = Modifier.weight(1f))
        Box(
            Modifier.size(51.dp, 31.dp).clip(CircleShape)
                .background(if (value) KatAccent else Color(0xFF39393D)).padding(2.dp),
            contentAlignment = if (value) Alignment.CenterEnd else Alignment.CenterStart
        ) {
            Box(Modifier.size(27.dp).background(Color.White, CircleShape))
        }
    }
}
@Composable internal fun LanguageLegendRow(icon:String,label:String,id:String,badge:String?=null,available:Boolean=true) {
    Row(Modifier.fillMaxWidth().padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(32.dp,28.dp),contentAlignment=Alignment.Center) {
            KatIcon(icon,if(available)KatAccent else Muted.copy(alpha=.4f),Modifier.size(22.dp).testTag("language.legend.icon.$id"))
            if(badge!=null)Text(badge,fontSize=11.sp,color=KatAccent,modifier=Modifier.align(Alignment.BottomEnd).background(Grouped,CircleShape))
        }
        Note(label)
    }
}
@Composable internal fun LanguageSearchField(
    query:String, tag:String, modifier:Modifier=Modifier, placeholder:String=tr("Название или код языка"), onChange:(String)->Unit
) {
    Row(modifier.padding(vertical=12.dp).fillMaxWidth().background(Grouped,RoundedCornerShape(10.dp))
        .heightIn(min=48.dp).padding(start=12.dp,end=4.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
        KatIcon("search",Muted,Modifier.size(18.dp))
        BasicTextField(query,onChange,modifier=Modifier.weight(1f).padding(vertical=10.dp).testTag(tag).semantics { contentDescription=placeholder },textStyle=LabelStyle.copy(color=Color.White,fontSize=KatType.languageSearch),singleLine=true,cursorBrush=SolidColor(KatAccent),decorationBox={ inner -> if(query.isEmpty())Text(placeholder,color=Muted,fontSize=KatType.languageSearch);inner() })
        if(query.isNotEmpty()) GlyphButton("close", tr("Очистить поиск"), "$tag.clear", size=48) {
            onChange("")
        }
    }
}

@Composable private fun LanguageSheet(state:TranslatorState,source:Boolean,openVoice:(String)->Unit,done:()->Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var legend by rememberSaveable { mutableStateOf(false) }
    var pendingVoice by rememberSaveable { mutableStateOf("") }
    val download=rememberPackageDownload(state) { if(pendingVoice.isNotEmpty())openVoice(pendingVoice) }
    val states by state.packages.states.collectAsState()
    val restored by state.packages.restored.collectAsState()
    val catalog=state.packages.catalog
    val online = if (state.mode == "voice") state.onlineVoice else state.planEnabled
    val uiLanguage = LocalUiLanguage.current
    val index = remember(online, uiLanguage) {
        LanguagePickerIndexCache.index(TranslationLanguages.choices(online), uiLanguage, LanguagePickerIndex.Order.DISPLAY)
    }
    val favorites = state.favorites
    val groups = remember(index, query, favorites) { index.sections(query, favorites) }
    val availableById = remember(catalog) { catalog.filter { it.unavailableReason == null }.associateBy { it.id } }
    val recognitionIDs = remember(catalog) {
        catalog.asSequence().filter { it.category == PackageCategory.RECOGNITION && it.unavailableReason == null }
            .flatMap { it.languages.asSequence() }.toSet()
    }
    val ocrIDs = remember(catalog) {
        catalog.asSequence().filter { it.category == PackageCategory.OCR && it.backend == "ocr" }
            .flatMap { it.languages.asSequence() }.toSet()
    }
    val favoriteTitle=tr("Избранные");val allTitle=tr("Все языки")
    // Like the model's language search and the iOS picker, prioritize actual
    // results over the explanatory card when typing on a small screen.
    val keyboardVisible = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    val showOverview = query.isBlank() && !keyboardVisible
    val autoTitle = tr("Авто")
    val showAuto = source && state.mode == "text" && (query.isBlank() ||
        query.trim().equals("auto", ignoreCase=true) || query.trim().equals(autoTitle, ignoreCase=true))
    val listState = rememberLazyListState()
    LaunchedEffect(query) { if (query.isNotBlank()) listState.scrollToItem(0) }
    val searchScope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().padding(horizontal=20.dp)) {
        LanguageSearchField(query,"language.search") {
            query=it
            if (it.isEmpty()) searchScope.launch { listState.scrollToItem(0) }
        }
        LazyColumn(Modifier.weight(1f).testTag("language.list"),state=listState,verticalArrangement=Arrangement.spacedBy(4.dp)) {
            if(showAuto)item {
                Row(Modifier.fillMaxWidth().heightIn(min=56.dp).clickable { state.chooseLanguage("auto",true);done() }.testTag("language.row.auto"),verticalAlignment=Alignment.CenterVertically) {
                    Text("◎",fontSize=23.sp,modifier=Modifier.width(36.dp));Text(tr("Авто"),fontSize=KatType.languageRowTitle,modifier=Modifier.weight(1f));if(state.source=="auto")KatIcon("check")
                }
            }
            if(showOverview)item {
                Column(Modifier.fillMaxWidth().background(Grouped,RoundedCornerShape(12.dp)).padding(12.dp)) {
                    Note((if(online)"ChatGPT" else translationChoiceName(state.translationModel))+tr(" · в текстовом режиме: %@", " · text mode: %@", (index.rows.size)))
                    TextButton(contentPadding=GroupActionPadding,onClick={legend=!legend},modifier=Modifier.testTag("language.legend")) { Text((if(legend)"⌄ " else "› ")+tr("О значках и поддержке языков")) }
                    if(legend) {
                        LanguageLegendRow("mic",tr("Распознавание речи поддерживается"),"recognition")
                        LanguageLegendRow("speaker",tr("Озвучка готова"),"ready")
                        LanguageLegendRow("speaker",tr("Озвучка доступна — голос нужно скачать"),"download",badge="↓")
                        LanguageLegendRow("speaker",tr("Проверяем скачанные файлы озвучки"),"checking",badge="◷")
                        LanguageLegendRow("speaker",tr("Озвучка недоступна"),"unavailable",available=false)
                        Note(tr("Нажмите на динамик, чтобы скачать голос и открыть его настройки."))
                        Note(tr("Новые языки подключены по списку модели. Качество перевода на телефоне ещё не проверено для каждой пары."))
                    }
                }
            }
            if(groups.isEmpty && !showAuto)item { Note(tr("Язык не найден")) }
            listOf(groups.favorites to favoriteTitle,groups.others to allTitle).forEach { (languages,title) ->
                if(query.isBlank() && languages.isNotEmpty())item { Text(title,color=Muted,fontSize=13.sp,modifier=Modifier.padding(top=16.dp,bottom=8.dp)) }
                items(languages,key={it.id}) { language ->
                    val id=language.id
                    val recognition = id in recognitionIDs
                    // selectedVoice itself evaluates the installed candidates. Do it
                    // once, not again for each package examined by firstOrNull.
                    val voice = state.selectedVoice(id)?.let(availableById::get)
                    val voiceReady=voice!=null && states[voice.id]?.phase==PackagePhase.INSTALLED
                    val candidateSource=if(source)id else state.currentSource
                    val limitation=when {
                        state.mode=="voice" && candidateSource!="auto" && candidateSource !in recognitionIDs -> tr("Голосовой ввод недоступен · используйте текст")
                        !state.planEnabled && state.mode=="camera" && candidateSource!="auto" && OcrRouting.mlKitScript(candidateSource)==null && candidateSource !in ocrIDs -> tr("Камера не распознаёт · используйте текст")
                        else -> null
                    }
                    Row(Modifier.fillMaxWidth().heightIn(min=64.dp),verticalAlignment=Alignment.CenterVertically) {
                        Row(Modifier.weight(1f).clickable(enabled=limitation==null) { state.chooseLanguage(id,source);done() }.padding(vertical=8.dp).testTag("language.row.$id"),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                            LanguageFlag(id,"language.row.$id.flag",size=23.sp)
                            val primary = language.title
                            Column(Modifier.weight(1f)) {
                                Text(primary, fontSize = KatType.languageRowTitle, color = if(limitation == null) Color.White else Muted,
                                    modifier = Modifier.testTag("language.row.$id.title"))
                                language.subtitle?.let {
                                    Text(it, fontSize = KatType.languageRowSubtitle, color = Muted)
                                }
                                limitation?.let { Note(it) }
                            }
                            if(id==(if(source)state.currentSource else state.target))KatIcon("check",modifier=Modifier.size(16.dp))
                        }
                        KatIcon("mic",if(recognition)KatAccent else Muted.copy(alpha=.4f),Modifier.size(22.dp).testTag("language.speech.$id"))
                        Box {
                            GlyphButton("speaker",(if(voiceReady)tr("Голоса: ") else tr("Скачать голос: "))+language.title,"language.voice.$id",voice!=null && restored,size=40) { if(voiceReady)openVoice(id) else if(voice!=null) { pendingVoice=id;download(listOf(voice.id)) } }
                            if(voice!=null && !voiceReady)Text(if(restored)"↓" else "◷",fontSize=11.sp,modifier=Modifier.align(Alignment.BottomEnd).background(Color.Black,CircleShape))
                        }
                        TextButton(onClick={state.toggleFavorite(id)},contentPadding=PaddingValues(0.dp),modifier=Modifier.size(40.dp).testTag("language.favorite.$id")) { Text(if(id in favorites)"★" else "☆",fontSize=22.sp) }
                    }
                }
            }
        }
    }
}
@Composable private fun PlanConsent(state:TranslatorState, proposed:PlanMode?, close:()->Unit) {
    val disclosure=if(proposed==PlanMode.ONLINE)tr("В режиме «Онлайн» Kat отправляет в OpenAI текст, включая готовую расшифровку речи с микрофона, или выбранное изображение целиком. Звук остаётся на устройстве. Используются лимиты вашего плана ChatGPT.")
        else tr("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT.")
    proposed?.let { choice ->
        AlertDialog(onDismissRequest={close()},title={Text(tr("Разрешить отправку в OpenAI?"))},text={Text(disclosure)},
            confirmButton={ TextButton(onClick={state.choosePlan(choice,confirmed=true);close()}) { Text(tr("Разрешить")) } },
            dismissButton={ TextButton(onClick={close()},modifier=Modifier.testTag("plan.cancel")) { Text(tr("Отменить")) } })
    }
}

@Composable private fun QuickPlanSwitch(state:TranslatorState, modifier:Modifier=Modifier, locked:Boolean=false) {
    var proposed by remember { mutableStateOf<PlanMode?>(null) }
    val enabled=!state.busy && !state.recording && !state.chatBusy && !locked
    Column(modifier.fillMaxWidth(),horizontalAlignment=Alignment.CenterHorizontally) {
        Row(Modifier.widthIn(max=420.dp).fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Color(0xFF232326)).padding(3.dp)) {
            state.planMode.quickChoices.forEach { choice ->
                val active=choice==state.planMode
                val label=when(choice) {
                    PlanMode.OFFLINE -> tr("Офлайн")
                    PlanMode.AUTOMATIC -> tr("Авто")
                    PlanMode.ONLINE -> tr("Онлайн")
                }
                Box(Modifier.weight(1f).heightIn(min=38.dp).clip(RoundedCornerShape(22.dp))
                    .background(if(active)KatAccent else Color.Transparent)
                    .clickable(enabled=enabled) {
                        if(!active) {
                            if(state.consent.requires(choice))proposed=choice else state.choosePlan(choice)
                        }
                    }.semantics { selected=active;role=Role.RadioButton }
                    .testTag("translation.access."+choice.name.lowercase()),contentAlignment=Alignment.Center) {
                    Text(label,fontSize=14.sp,fontWeight=FontWeight.SemiBold,color=if(active)Color.Black else Color.White)
                }
            }
        }
        if(state.mode=="voice" && state.planEnabled) Text(if(state.onlineVoice)tr("Речь распознаётся на устройстве. В ChatGPT отправляется только текст.") else tr("Голос")+" · "+tr("Офлайн"),fontSize=12.sp,color=Muted)
        if(state.mode=="camera" && (state.currentSource!="auto" || state.planMode==PlanMode.ONLINE || state.qualitySwitch.visible)) {
            val quality = state.qualitySwitch
            AdditionalTranslationOptions("camera.additional", activeTwoWay = state.dialog != null,
                activeQuality = quality.visible && quality.checked,
                activeTone = state.effectiveTranslationTone.takeUnless { it==TranslationTone.NATURAL }) {
                if(state.currentSource!="auto") ToggleRow(tr("Перевод в обе стороны"), state.twoWay, enabled = enabled,
                    tag = "camera.twoWay", action = state::changeTwoWay)
                if(quality.visible) ToggleRow(tr("Более точный перевод"),quality.checked,
                    enabled=quality.enabled,tag="camera.highAccuracy",action=state::changeTranslationAccuracy)
                if(state.planMode==PlanMode.ONLINE) TranslationTonePicker(state,"camera.tone")
            }
        }
        if(state.planEnabled && !state.chatConnected) {
            TextButton(enabled=enabled,onClick={ state.chatLogin(false) },modifier=Modifier.testTag("translation.access.connect")) {
                Text(tr("Войти через ChatGPT"))
            }
        }
    }
    PlanConsent(state,proposed) { proposed=null }
}

@Composable internal fun ChatPlanSettings(state:TranslatorState, setup:Boolean=false) {
    var proposed by remember { mutableStateOf<PlanMode?>(null) }
    val disclosure=tr("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT.")
    Group("") {
        MenuSetting(tr("Режим перевода"),state.planMode.name,
            listOf("OFFLINE" to tr("Офлайн"),"AUTOMATIC" to tr("Авто"),"ONLINE" to tr("Онлайн")),"settings.chatgpt") { name ->
            val mode=PlanMode.valueOf(name)
            if(state.consent.requires(mode))proposed=mode else state.choosePlan(mode)
        }
        if(setup && !state.planEnabled)return@Group
        if(!setup && state.planEnabled) {
            ToggleRow(tr("Быстрый онлайн-перевод текста"),state.fastOnlineText,!state.busy && !state.recording && !state.chatBusy,tag="chatgpt.fastText",action=state::changeFastOnlineText)
            Note(tr("Меньше рассуждений; качество сложных переводов может отличаться."))
        }
        if(state.consent.content)TextButton(onClick=state::forgetConsent,enabled=!state.busy && !state.recording) {
            Text(tr("Забыть разрешение и перейти в офлайн"))
        }
        if(state.chatConnected)Note(tr("ChatGPT подключён"))
        else Note(tr("Вход открывается через HTTPS. Для возврата в Kat используется локальный адрес 127.0.0.1. Если браузер предупреждает о небезопасном соединении, закройте окно и не вводите пароль."))
        if(state.chatBusy)TextButton(onClick=state::cancel) { Text(tr("Отменить")) }
        else TextButton(enabled=!state.busy && !state.recording,onClick={ state.chatLogin(state.chatConnected) }) {
            Text(if(state.chatConnected)tr("Выйти из ChatGPT") else tr("Войти через ChatGPT"))
        }
        state.chatNotice?.let { Note(it) }
        if(state.chatConnected && state.planEnabled)TextButton(onClick={state.choosePlan(state.planMode)}) { Text(tr("Повторить подключение")) }
    }
    if (!setup) SettingsHelp("plan") {
        Note(tr("Офлайн — на устройстве. Авто — сначала ChatGPT, при отсутствии связи или лимита используется скачанная модель. Онлайн — только ChatGPT."))
        Note(tr("В режиме «Онлайн» Kat распознаёт речь на устройстве и отправляет в ChatGPT только текст реплики. В режимах «Авто» и «Офлайн» голос переводится на устройстве. Озвучка и обработка аудиофайлов всегда локальные."))
        Note(disclosure)
    }
    PlanConsent(state,proposed) { proposed=null }
}

private const val settingsPrefix = "settings."

@Composable private fun sectionTitle(route: String): String = when (route) {
    "settings.plan" -> tr("Перевод и ChatGPT")
    "settings.record" -> tr("Управление записью")
    "settings.speech" -> tr("Распознавание речи")
    "settings.keyboard" -> tr("Клавиатура Kat")
    "settings.history" -> tr("История переводов")
    "settings.device" -> tr("Память и диагностика")
    else -> tr("О приложении")
}

@Composable internal fun translationChoiceName(choice: String): String = when (choice) {
    AUTO_TRANSLATION -> tr("Авто")
    "index" -> "Index 9B"
    "vox" -> "VoxNexus"
    else -> choice
}

@Composable private fun SettingsIndex(state: TranslatorState, navigate: (String) -> Unit) {
    val plan = when (state.planMode) {
        PlanMode.OFFLINE -> tr("Офлайн")
        PlanMode.AUTOMATIC -> tr("Авто")
        PlanMode.ONLINE -> tr("Онлайн")
    }
    val translation = translationChoiceName(state.translationModel)
    val recognizer = when (state.setupRecognizer) {
        "tinyasr" -> "TinyASR"
        "whisper" -> "Whisper"
        "classic" -> tr("Для каждого языка")
        "system" -> "Android"
        "automatic" -> tr("Авто")
        else -> state.packages.catalog.firstOrNull { it.id == state.setupRecognizer }?.title ?: tr("Модели")
    }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        SettingsLinks {
            SettingsLink("setup", "setup", "", navigate, tr("Быстрая настройка"))
            SettingsLink("plan", "swap", plan, navigate)
            SettingsLink("models", "models", translation, navigate, tr("Модели"))
            SettingsLink("ocr", "image", "", navigate, tr("Распознавание текста"))
            SettingsLink("downloads", "download", "", navigate, tr("Загрузки"), last = true)
        }
        SettingsLinks {
            SettingsLink("record", "mic", if (state.recordingMode == "hold") tr("Удержание") else tr("Нажатие"), navigate)
            SettingsLink("speech", "chart", recognizer, navigate)
            SettingsLink("keyboard", "keyboard", "", navigate)
            SettingsLink("voices", "speaker", "", navigate, tr("Голоса и образцы"), last = true)
        }
        SettingsLinks {
            SettingsLink("history", "history", "", navigate)
            SettingsLink("device", "settings", "", navigate, last = true)
        }
        SettingsLinks {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).heightIn(min = 56.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                SettingsCategoryIcon("language", "globe")
                MenuSetting(tr("Язык приложения"),state.interfaceLanguage,listOf("system" to tr("Как в системе"),"ru" to "Русский","en" to "English","es" to "Español","tr" to "Türkçe"),"settings.interfaceLanguage",state::changeInterfaceLanguage)
            }
            LinkDivider()
            SettingsLink("about", "info", AppUpdateBadge(), navigate, last = true)
        }
    }
}

@Composable private fun SettingsLinks(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(LocalGroupBackground.current), content = content)
}

@Composable private fun LinkDivider() {
    HorizontalDivider(Modifier.padding(start = 60.dp), thickness = .5.dp, color = Color.White.copy(alpha = .12f))
}

/** Same category badge and title column for every root settings destination. */
@Composable private fun SettingsCategoryIcon(id: String, icon: String) {
    val color = when (id) {
        "setup" -> Color(0xFF5856D6)
        "models", "downloads", "keyboard" -> Color(0xFF007AFF)
        "plan", "ocr", "device" -> Color(0xFF168A92)
        "record", "speech" -> Color(0xFFE84248)
        "voices", "language" -> Color(0xFF9B51CF)
        "history" -> Color(0xFFD78016)
        else -> Color(0xFF68686D)
    }
    Box(Modifier.size(32.dp).clip(RoundedCornerShape(8.dp)).background(color),
        contentAlignment = Alignment.Center) {
        KatIcon(icon, Color.White, Modifier.size(18.dp).clearAndSetSemantics {})
    }
}

@Composable private fun SettingsLink(
    id: String, icon: String, value: String, navigate: (String) -> Unit, label: String? = null, last: Boolean = false
) {
    val route = when(id) {
        "setup","models","voices","downloads" -> id
        "ocr" -> "ocrModels"
        else -> settingsPrefix + id
    }
    Row(Modifier.fillMaxWidth().testTag("settings.open.$id").clickable(role = Role.Button) { navigate(route) }
        .heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        SettingsCategoryIcon(id, icon)
        SettingLabel(label ?: sectionTitle(route), value, Modifier.widthIn(max = 124.dp))
        KatIcon("next", Muted, Modifier.size(14.dp))
    }
    if (!last) LinkDivider()
}

@Composable internal fun SettingsHelp(id: String, content: @Composable ColumnScope.() -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().testTag("settings.help.$id")
            .toggleable(value = expanded, role = Role.Button, onValueChange = { expanded = it })
            .heightIn(min = 48.dp).padding(horizontal = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            KatIcon("info", KatAccent, Modifier.size(18.dp))
            Text(if (expanded) tr("Скрыть пояснения") else tr("Подробнее"), fontSize = 15.sp, color = KatAccent)
            KatIcon(if (expanded) "down" else "next", KatAccent, Modifier.size(14.dp))
        }
        if (expanded) Column(Modifier.testTag("settings.notes.$id").padding(horizontal = 6.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

@Composable private fun SettingsSheet(route:String,state:TranslatorState,navigate:(String)->Unit,retention:List<Int>,updateRetention:(List<Int>)->Unit,clear:()->Unit) {
    fun update(index:Int,value:Int) { updateRetention(retention.toMutableList().apply { this[index]=value }) }
    val context=LocalContext.current
    Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
        when (route) {
            "settings.plan" -> ChatPlanSettings(state)
            "settings.keyboard" -> KatKeyboardSettings(state) { navigate("models") }
            "settings.record" -> {
                SettingsGroup("") {
                    MenuSetting(tr("Кнопка микрофона"),state.recordingMode,listOf("hold" to tr("Удерживать для записи"),"toggle" to tr("Нажать для старта / остановки")),"settings.recordingMode",state::changeRecordingMode)
                    SettingRow(tr("Остановка после тишины"),"${state.silenceSeconds} "+tr("с","s"))
                    IosSlider(state.silenceSeconds,1,30,tr("Тишина до остановки записи в секундах"),"settings.recordingSilence",state::setSilence)
                    StepperSetting(tr("Лимит записи"),state.recordingMinutes,1,30,"recording.limit.stepper",state::setRecordingLimit,"${state.recordingMinutes} "+tr("мин","min"))
                }
                SettingsHelp("record") {
                    Note(tr("При удержании запись идёт до отпускания кнопки или лимита. Остановка после тишины действует в режиме нажатия. Настройки применяются со следующей записи.","When holding, recording continues until release or the time limit. Silence stops recording in tap mode. Changes apply to the next recording."))
                }
            }
            "settings.speech" -> {
                SettingsGroup("") {
                    val current=state.effectiveRecognitionPackage
                    if(current!=null)SettingRow(tr("Выбор распознавания","Recognition model"),current.title)
                    FluidRecommendation(state,"settings")
                    TextButton(onClick={navigate("setup")},modifier=Modifier.testTag("settings.recognition.setup")) { Text(tr("Быстрая настройка")) }
                    listOf("automatic" to tr("Авто"),"tinyasr" to "TinyASR","classic" to tr("Для каждого языка"),"system" to tr("Android — на устройстве","Android — on device"),"whisper" to "Whisper").forEach { (id,title) ->
                        val enabled=(id!="system" || state.systemRecognitionAvailable)
                        Row(Modifier.fillMaxWidth().heightIn(min=44.dp).clickable(enabled=enabled) { state.changeRecognitionPreference(id) }.testTag("settings.recognition.$id"),verticalAlignment=Alignment.CenterVertically) {
                            Text(title,color=if(enabled)Color.White else Muted,modifier=Modifier.weight(1f))
                            if(state.setupRecognizer==id)KatIcon("check")
                        }
                    }
                    ToggleRow(tr("Исправлять дату и время"),state.whisperDateTimeRepair,tag="settings.whisperDateTimeRepair",action=state::changeWhisperDateTimeRepair)
                    TextButton(contentPadding=GroupActionPadding,onClick={navigate("models")},modifier=Modifier.testTag("settings.recognition.models")) { Text(tr("Модели распознавания")) }
                }
                SettingsHelp("speech") {
                    Note(tr("«Авто» использует результаты проверки в быстрой настройке или проверенные правила совместимости. Проверки не запускаются во время перевода. Ручной выбор сохраняется.","Auto uses Quick Setup test results or validated compatibility rules. Tests never start during translation. Manual choices remain unchanged."))
                    Note(tr("Whisper повторно проверяет неоднозначные дату и время в русской речи. Может увеличить ожидание."))
                    Note(tr("Режим «Для каждого языка» выбирает GigaAM для русского, Parakeet для английского и Whisper для остальных языков."))
                    Note(tr("Parakeet Ultra использует Apple CoreML и недоступен на Android.","Parakeet Ultra requires Apple CoreML and is unavailable on Android."))
                }
                SettingsGroup(tr("Экспериментально")) {
                    ToggleRow(tr("Обрабатывать во время записи"),state.recordingPreprocessing,tag="settings.recordingPreprocessing",action=state::changeRecordingPreprocessing)
                    if(state.recordingPreprocessing)ToggleRow(tr("Проверять текст после записи"),state.recordingVerification,tag="settings.recordingPreviewVerification",action=state::changeRecordingVerification)
                }
                SettingsHelp("preprocessing") {
                    Note(tr("Готовить перевод законченных фраз заранее. Озвучка начнётся после остановки. На Android пока для Whisper с Index без экономии памяти; возможны ошибки на стыках фраз.","Prepare translations of completed phrases. Speech starts after recording stops. On Android this requires Whisper and Index with memory saving off; phrase boundaries may contain errors."))
                    if(state.recordingPreprocessing)Note(tr("Проверка повторно распознаёт запись и обновляет изменившиеся фразы перед озвучкой. Увеличивает ожидание и не гарантирует точность перевода."))
                }
            }
            "settings.device" -> {
                SettingsGroup(tr("Память")) {
                    ToggleRow(tr("Загружать модель при запуске"),state.automaticLoad,tag="settings.automaticModelLoad",action=state::changeAutomaticLoad)
                    ToggleRow(tr("Экономия памяти"),state.memorySaving,tag="settings.memorySaving",action=state::changeMemorySaving)
                }
                SettingsHelp("memory") {
                    Note(tr("Заранее подготавливать скачанные модели при открытии или возврате в приложение. Если отключено или включена экономия памяти, модели загружаются автоматически при первом запросе.","Warm installed models on opening or returning to the app. If disabled or memory saving is on, models load automatically on the first request."))
                    Note(tr("Выгружать модели между этапами. Меньше расход памяти, но больше ожидание загрузки."))
                }
                SettingsGroup(tr("Интерфейс")) { ToggleRow(tr("Показывать диагностику"),state.showTechnical,tag="settings.technical",action=state::setTechnical) }
                SettingsHelp("diagnostics") {
                    Note(tr("Показывать на главном экране значок с расходом памяти и времени обработки."))
                }
            }
            "settings.history" -> {
                SettingsGroup(tr("Текстовая история")) {
                    ToggleRow(tr("Сохранять текст переводов"),state.recordHistory,tag="settings.recordText",action=state::setHistory)
                    RetentionEditor(tr("Хранить переводов"),"text",retention[0],retention[1],{update(0,it)},{update(1,it)})
                }
                SettingsHelp("text") {
                    Note(tr("Если отключить, новый текст не попадёт в историю. Сохранённые записи останутся."))
                }
                SettingsGroup(tr("Озвученные переводы")) {
                    ToggleRow(tr("Сохранять аудио переводов"),state.recordAudio,tag="history.recordAudio",action=state::changeRecordAudio)
                    RetentionEditor(tr("Хранить аудиофайлов"),"audio",retention[2],retention[3],{update(2,it)},{update(3,it)})
                }
                SettingsHelp("audio") {
                    Note(tr("Отключение сохранения не мешает озвучке. Ранее сохранённые аудиофайлы останутся. Сохраняются озвучка и исходная запись микрофона.","Turning saving off does not disable speech. Existing audio files remain. Synthesized speech and the original microphone recording are saved."))
                }
                SettingsGroup(tr("Изображения с переводом")) {
                    ToggleRow(tr("Сохранять изображения с переводом"),state.recordImages,tag="history.recordImages",action=state::changeRecordImages)
                    RetentionEditor(tr("Хранить изображений"),"image",retention[4],retention[5],{update(4,it)},{update(5,it)})
                }
                SettingsHelp("images") {
                    Note(tr("Готовые изображения сохраняются после перевода. Исходные файлы не изменяются. Хранение картинок и распознанного текста настраивается отдельно."))
                }
                Note(tr("Настройки сохраняются автоматически. Очистка по новым лимитам выполняется при закрытии настроек. 0 дней отключает удаление по возрасту.","Settings are saved automatically. Cleanup using the new limits runs when settings are closed. Zero days disables deletion by age."))
                SettingsGroup("") { TextButton(contentPadding=GroupActionPadding,onClick=clear,modifier=Modifier.testTag("settings.clearHistory")) { Text(tr("Очистить историю"),color=Color(0xFFFF6961)) } }
                SettingsHelp("clear") {
                    Note(tr("Удалить все сохранённые переводы, аудиофайлы и изображения. Настройки сохранения останутся прежними."))
                }
            }
            "settings.about" -> {
                SettingsGroup("") {
                    Text("Kat translator",fontWeight=FontWeight.SemiBold)
                    Note(tr("Офлайн-переводчик голоса, текста и изображений. ИИ-модели работают на вашем Android после скачивания нужных пакетов.","Offline voice, text and image translator. AI models run on your Android device after downloading the required packages."))
                    val version=remember { context.packageManager.getPackageInfo(context.packageName,0) }
                    var versionCopied by remember { mutableStateOf(false) }
                    LaunchedEffect(versionCopied) { if(versionCopied) { kotlinx.coroutines.delay(3000);versionCopied=false } }
                    Column(Modifier.fillMaxWidth().clickable { copy(context,"Kat translator\n${version.versionName} (${version.longVersionCode})");versionCopied=true }.testTag("settings.copyVersion")) {
                        SettingRow(tr("Версия"),version.versionName.orEmpty());SettingRow(tr("Сборка"),version.longVersionCode.toString())
                        Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) { KatIcon(if(versionCopied)"check" else "copy");Note(if(versionCopied)tr("Скопировано","Copied") else tr("Скопировать версию и сборку","Copy version and build")) }
                    }
                    if (state.packages.catalog.any { it.backend == "vox" }) {
                        Note("Powered by VoxNexus")
                        var showTerms by remember { mutableStateOf(false) }
                        SettingRow(tr("Условия использования модели"), action = { showTerms = !showTerms })
                        if (showTerms) {
                            val notices = remember {
                                listOf("NOTICE", "LICENSE", "GEMMA_TERMS", "RUNTIME_LICENSE").joinToString("\n\n") { name ->
                                    context.assets.open("vox/$name").bufferedReader().use { it.readText() }
                                }
                            }
                            Note(notices)
                        }
                    }
                    SettingRow(tr("Определение языка — лицензии"),action={navigate("licenses")})
                    SettingRow(tr("Конфиденциальность и точность"),action={navigate("privacy")})
                }
                AppUpdateSettings()
            }
        }
    }
}
@Composable private fun SettingsGroup(title:String,content:@Composable ColumnScope.()->Unit) {
    Column(Modifier.padding(top=if(title.isEmpty())0.dp else 20.dp)) { Group(title,content) }
}
@Composable internal fun MenuSetting(title:String,value:String,options:List<Pair<String,String>>,tag:String,choose:(String)->Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box(Modifier.testTag(tag)) {
        SettingRow(title,options.firstOrNull { it.first==value }?.second.orEmpty()) { expanded=true }
        DropdownMenu(expanded,onDismissRequest={expanded=false}) {
            options.forEach { (id,label) -> DropdownMenuItem(text={Text(label,fontSize=KatType.settingsLabel)},onClick={choose(id);expanded=false},modifier=Modifier.testTag("$tag.$id"),trailingIcon={if(id==value)KatIcon("check")}) }
        }
    }
}
/** Native Slider semantics/keyboard/touch behavior with the current iOS track and thumb. */
@Composable private fun IosSlider(value:Int,min:Int,max:Int,label:String,tag:String,change:(Int)->Unit) {
    val fraction=((value-min).toFloat()/(max-min)).coerceIn(0f,1f)
    Slider(
        value=value.toFloat(),onValueChange={change(kotlin.math.round(it).toInt())},
        valueRange=min.toFloat()..max.toFloat(),steps=(max-min-1).coerceAtLeast(0),
        modifier=Modifier.fillMaxWidth().height(40.dp).testTag(tag).semantics { contentDescription=label },
        thumb={Box(Modifier.size(28.dp).background(Color.White,CircleShape).border(.5.dp,Color(0xFFE4E4E7),CircleShape))},
        track={Canvas(Modifier.fillMaxWidth().height(4.dp)) {
            val middle=size.height/2
            drawLine(Color(0xFF5A5A5E),androidx.compose.ui.geometry.Offset(0f,middle),androidx.compose.ui.geometry.Offset(size.width,middle),size.height,androidx.compose.ui.graphics.StrokeCap.Round)
            drawLine(KatAccent,androidx.compose.ui.geometry.Offset(0f,middle),androidx.compose.ui.geometry.Offset(size.width*fraction,middle),size.height,androidx.compose.ui.graphics.StrokeCap.Round)
        }}
    )
}
@Composable private fun StepperSetting(title:String,value:Int,min:Int,max:Int,tag:String,change:(Int)->Unit,label:String=value.toString()) {
    Row(Modifier.fillMaxWidth().testTag(tag),verticalAlignment=Alignment.CenterVertically) {
        Text(title,modifier=Modifier.weight(1f));Text(label,color=Muted,modifier=Modifier.padding(end=12.dp))
        Row(Modifier.clip(RoundedCornerShape(8.dp)).background(Color.White.copy(alpha=.08f)),verticalAlignment=Alignment.CenterVertically) {
            TextButton(onClick={change(value-1)},enabled=value>min,contentPadding=PaddingValues(0.dp),modifier=Modifier.size(44.dp,34.dp).testTag("$tag.minus")) { Text("−",fontSize=22.sp) }
            Box(Modifier.width(1.dp).height(20.dp).background(Muted.copy(alpha=.4f)))
            TextButton(onClick={change(value+1)},enabled=value<max,contentPadding=PaddingValues(0.dp),modifier=Modifier.size(44.dp,34.dp).testTag("$tag.plus")) { Text("+",fontSize=22.sp) }
        }
    }
}
@Composable private fun RetentionEditor(title:String,kind:String,count:Int,days:Int,changeCount:(Int)->Unit,changeDays:(Int)->Unit) {
    val focus = LocalFocusManager.current
    Row(verticalAlignment=Alignment.CenterVertically) {
        Text(title,modifier=Modifier.weight(1f))
        BasicTextField(
            value = count.toString(),
            onValueChange = { it.toIntOrNull()?.let { number -> changeCount(number.coerceIn(0, 10000)) } },
            singleLine = true,
            textStyle = LabelStyle.copy(color = Color.White, textAlign = TextAlign.End),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
            modifier = Modifier.width(80.dp).testTag("settings.${kind}Count")
        )
    }
    StepperSetting(if(count==0)tr("Без ограничения") else tr("Последние %@", "Last %@", (count)),count,0,10000,"settings.${kind}Count.stepper",changeCount,"")
    Text(if(days==0)tr("Не удалять по возрасту") else tr("Хранить %@ дней", "Keep for %@ days", (days)),fontSize=15.sp)
    IosSlider(days,0,365,tr("Хранение в днях","Retention in days"),"settings.${kind}Days",changeDays)
}
@Composable private fun HistorySheet(state:TranslatorState,delete:(String)->Unit,viewImage:(String)->Unit) {
    val rows=state.history
    var query by remember { mutableStateOf("") }
    val term=query.trim()
    val list=key(term) { rememberLazyListState() }
    val dates=remember(java.util.Locale.getDefault()) { DateFormat.getDateTimeInstance(DateFormat.SHORT,DateFormat.SHORT) }
    var matches by remember(rows,term) { mutableStateOf<List<HistorySearch.Hit>?>(null) }
    LaunchedEffect(rows,term) {
        if(term.isNotEmpty()) {
            delay(100)
            matches=withContext(Dispatchers.Default) { HistorySearch.find(rows,term) { ensureActive() } }
        }
    }
    val hits=matches
    val count=if(term.isEmpty())rows.size else hits?.size ?: 0
    fun row(index:Int)=hits?.get(index)?.entry ?: rows[index]
    Column(Modifier.fillMaxSize()) {
        if(rows.isNotEmpty() || query.isNotEmpty()) {
            LanguageSearchField(query,"history.search",Modifier.padding(horizontal=20.dp),tr("Поиск по истории")) { query=it }
        }
        LazyColumn(Modifier.fillMaxWidth().weight(1f).testTag("history.list"),state=list,
            contentPadding=PaddingValues(20.dp),verticalArrangement=Arrangement.spacedBy(24.dp)) {
            if(rows.isEmpty())item {
                Column(Modifier.fillMaxWidth().padding(vertical=40.dp),horizontalAlignment=Alignment.CenterHorizontally,
                    verticalArrangement=Arrangement.spacedBy(12.dp)) {
                    KatIcon("history",Muted,Modifier.size(44.dp))
                    Text(tr("История пока пуста"),fontSize=22.sp,fontWeight=FontWeight.SemiBold)
                    Note(tr("Сохранение текста, аудио и изображений можно включить в настройках."))
                }
            } else if(hits?.isEmpty()==true)item {
                Box(Modifier.testTag("history.empty")) { Note(tr("Совпадений нет")) }
            }
            items(count,key={row(it).id}) { index ->
                HistoryRow(state,row(index),hits?.get(index),dates,delete,viewImage)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun HistoryRow(
    state:TranslatorState, entry:TranslationEntry, hit:HistorySearch.Hit?, dates:DateFormat,
    delete:(String)->Unit, viewImage:(String)->Unit
) {
    val context=LocalContext.current
    Group("") {
        Row(verticalAlignment=Alignment.CenterVertically) {
            Text(if(entry.translated.isBlank() && entry.originalAudio!=null)tr("Запись оригинала")+" · "+languageName(entry.source) else languageName(entry.source)+" → "+languageName(entry.target),fontSize=15.sp,fontWeight=FontWeight.SemiBold,modifier=Modifier.weight(1f))
            Text(dates.format(Date(entry.time)),fontSize=11.sp,color=Muted)
        }
        state.historyFile(entry.image)?.let { file ->
            HistoryImage(file,Modifier.fillMaxWidth().height(180.dp).clickable { viewImage(file.name) },thumbnail=true)
            TextButton(onClick={shareFile(context,file,"image/png")},modifier=Modifier.testTag("history.shareImage.${entry.id}")) { Text(tr("Поделиться изображением")) }
        }
        if(entry.original.isNotEmpty() || entry.translated.isNotEmpty()) {
            var expanded by rememberSaveable(entry.id) { mutableStateOf(false) }
            val long=maxOf(entry.original.length,entry.translated.length)>HistorySearch.PREVIEW
            SelectionContainer { Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
                if(entry.original.isNotEmpty())Text(if(expanded)entry.original else HistorySearch.preview(entry.original,hit?.original ?: -1),
                    color=Muted,modifier=Modifier.testTag("history.original.${entry.id}"))
                if(entry.translated.isNotEmpty())Text(if(expanded)entry.translated else HistorySearch.preview(entry.translated,hit?.translation ?: -1),
                    modifier=Modifier.testTag("history.translation.${entry.id}"))
            } }
            if(long)TextButton(onClick={expanded=!expanded},modifier=Modifier.testTag("history.expand.${entry.id}")) {
                Text(if(expanded)tr("Свернуть") else tr("Показать полностью"))
            }
            FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                if(entry.translated.isNotEmpty())TextButton(onClick={copy(context,entry.translated)}) { Text(tr("Скопировать перевод")) }
                if(entry.original.isNotEmpty())TextButton(onClick={copy(context,entry.original)}) { Text(tr("Скопировать оригинал")) }
            }
        } else Note(tr("Текст не сохранён или удалён по настройкам хранения"))
        listOf(entry.audio to tr("Послушать"),entry.originalAudio to tr("Воспроизвести запись оригинала")).forEach { (name,title) ->
            state.historyFile(name)?.let { file ->
                if(state.playingFile==file.name && state.playing)PlaybackControls(state)
                else TextButton(onClick={state.playHistory(file.name)},modifier=Modifier.testTag("history.playback.${file.name}")) { Text(title) }
                TextButton(onClick={shareFile(context,file,"audio/wav")},modifier=Modifier.testTag("history.shareAudio.${file.name}")) { Text(if(name==entry.originalAudio)tr("Поделиться записью оригинала") else tr("Поделиться озвучкой")) }
            }
        }
        TextButton(onClick={delete(entry.id)},modifier=Modifier.testTag("history.delete.${entry.id}")) { Text(tr("Удалить запись"),color=Color(0xFFFF6961)) }
    }
}

@Composable private fun HistoryImage(file:File?,modifier:Modifier=Modifier,thumbnail:Boolean=false) {
    val bitmap by produceState<android.graphics.Bitmap?>(null,file?.path,thumbnail) {
        value=null
        value=kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            file?.let {
                val bounds=android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds=true }
                android.graphics.BitmapFactory.decodeFile(it.path,bounds)
                var sample=1
                val limit=if(thumbnail)1024 else 2048
                while(maxOf(bounds.outWidth,bounds.outHeight)/sample>limit)sample*=2
                android.graphics.BitmapFactory.decodeFile(it.path,android.graphics.BitmapFactory.Options().apply { inSampleSize=sample })
            }
        }
    }
    Box(modifier.fillMaxWidth(),contentAlignment=Alignment.Center) {
        bitmap?.let { if(thumbnail)Image(it.asImageBitmap(),tr("Изображение с переводом"),modifier=Modifier.fillMaxSize()) else ZoomablePicture(it,modifier=Modifier.fillMaxSize().testTag("history.image.reader")) }
    }
}
@Composable private fun categoryName(category:PackageCategory)=when(category) { PackageCategory.TRANSLATION->tr("Перевод");PackageCategory.RECOGNITION->tr("Распознавание речи");PackageCategory.VOICE->tr("Голоса","Voices");PackageCategory.OCR->"OCR" }
@Composable internal fun phaseName(phase:PackagePhase)=when(phase) { PackagePhase.ABSENT->tr("Не установлено","Not installed");PackagePhase.QUEUED->tr("В очереди","Queued");PackagePhase.DOWNLOADING->tr("Скачивание","Downloading");PackagePhase.PAUSED->tr("Пауза","Paused");PackagePhase.VERIFYING->tr("Проверка","Verifying");PackagePhase.INSTALLING->tr("Установка","Installing");PackagePhase.INSTALLED->tr("Установлено","Installed");PackagePhase.ERROR->tr("Ошибка","Error") }
/** Shared images never instantiate a live camera or a runtime camera permission
 * gate. The host can return directly to the sharing activity. */
@OptIn(ExperimentalLayoutApi::class)
@Composable private fun SharedPhotoWorkspace(state:TranslatorState,open:(String)->Unit,visible:Boolean,onClose:()->Unit) {
    val context=LocalContext.current
    fun close() { state.cancel();onClose() }
    BackHandler(enabled=visible) { close() }
    var original by remember(state.image) { mutableStateOf(false) }
    val ready=state.output.isNotBlank() && !state.busy
    // Restore/install updates come from a StateFlow, not Compose state in
    // installedPath(). Observe them here even when the parent skips recomposition.
    val packageStatuses by state.packages.states.collectAsState()
    val packagesRestored by state.packages.restored.collectAsState()
    val resolved=remember(packageStatuses,packagesRestored,state.cameraSource,state.target,state.translationModel) {
        state.resolvedPairModel
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black).testTag("sharedImage.workspace")) {
        val columnHeight=maxHeight
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().padding(horizontal=14.dp,vertical=6.dp),verticalAlignment=Alignment.CenterVertically) {
                GlyphButton("close",tr("Закрыть"),"sharedImage.close") { close() }
                Text(tr("Перевод снимка"),fontSize=KatType.sectionTitle,fontWeight=FontWeight.SemiBold,textAlign=TextAlign.Center,modifier=Modifier.weight(1f))
                Spacer(Modifier.size(44.dp))
            }
            Column(Modifier.fillMaxWidth().heightIn(max=columnHeight*.32f).verticalScroll(rememberScrollState()).padding(horizontal=14.dp)) {
                QuickPlanSwitch(state)
                LanguagePairControls(state,open,camera=true)
            }
            Box(Modifier.weight(1f).fillMaxWidth().padding(8.dp),contentAlignment=Alignment.Center) {
                state.image?.let { bitmap ->
                    ZoomablePicture(bitmap,state.ocrBlocks,state.translatedBlocks,Modifier.fillMaxSize().testTag("sharedImage.preview"),original || !ready)
                }
                if(state.busy && state.image==null) CircularProgressIndicator()
            }
            Column(Modifier.fillMaxWidth().heightIn(max=columnHeight*.35f).verticalScroll(rememberScrollState())
                .padding(horizontal=20.dp,vertical=10.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                if(state.planEnabled && (state.sharedPhotoPending || !ready)) Note(tr("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT."))
                if(state.sharedPhotoPending && state.image!=null) Note(tr("Выберите языки и нажмите «Перевести»."))
                if(state.busy) Text(state.status,fontSize=KatType.note)
                if(ready) FlowRow(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween) {
                    TextButton(onClick={original=!original},modifier=Modifier.testTag("sharedImage.original")) { Text(if(original)tr("Перевод") else tr("Оригинал")) }
                    TextButton(onClick={open("cameraText")},modifier=Modifier.testTag("sharedImage.text")) { Text(tr("Перевод снимка")) }
                    GlyphButton("share",tr("Поделиться снимком"),"sharedImage.share",!original) {
                        state.exportPicture { shareFile(context,it,"image/png") }
                    }
                }
                if(state.image!=null && !ready) Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.End) {
                    // Preserve the preview and open the model list only on explicit request
                    // if the selected offline language pair has no available translator.
                    val canTranslate=state.planEnabled || resolved!=null
                    Pill(if(canTranslate)tr("Перевести") else tr("Скачать модели"),
                        if(canTranslate)"sharedImage.translate" else "sharedImage.models",!state.busy) {
                        if(canTranslate) { original=false;state.confirmSharedPhoto() }
                        else open("models")
                    }
                }
                ErrorText(state)
            }
        }
    }
}

@Composable private fun CameraWorkspace(state:TranslatorState,open:(String)->Unit,visible:Boolean) {
    val context=LocalContext.current
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    var cameraStatus by remember { mutableStateOf(org.openoffline.translator.android.camera.CameraStatus()) }
    var cameraRef by remember { mutableStateOf<org.openoffline.translator.android.camera.LiveCamera?>(null) }
    var zoom by remember { mutableFloatStateOf(1f) }
    val camera=remember {
        org.openoffline.translator.android.camera.LiveCamera(context,{cameraStatus=it}) { frame ->
            val owner=cameraRef;val revision=frame.revision
            state.receiveCameraFrame(frame) { owner?.revision==revision }
        }.also { cameraRef=it }
    }
    val cameraPermission=rememberRuntimePermission(Manifest.permission.CAMERA)
    val permissionGranted=cameraPermission.granted
    DisposableEffect(camera) { onDispose { state.stopLiveCamera();camera.close();cameraRef=null } }
    DisposableEffect(camera,lifecycle,permissionGranted,state.image) {
        val observer=androidx.lifecycle.LifecycleEventObserver { _,event ->
            if(event==androidx.lifecycle.Lifecycle.Event.ON_STOP) { state.stopLiveCamera();camera.stop() }
            if(event==androidx.lifecycle.Lifecycle.Event.ON_START && permissionGranted && state.image==null)camera.start()
        }
        lifecycle.addObserver(observer)
        if(permissionGranted && state.image==null && lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED))camera.start() else camera.stop()
        onDispose { lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(camera,state.busy,state.image,visible) { camera.setFrameDelivery(visible && !state.busy && state.image==null);if(!visible)state.stopLiveCamera() }
    val gallery=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { it?.let(state::loadImage) }
    fun close() { state.cancel();state.stopLiveCamera();camera.stop();state.mode=state.previousMode }
    BackHandler { close() }
    val frozen=state.image!=null
    var showOriginal by rememberSaveable(state.image) { mutableStateOf(false) }
    val shutter:@Composable ()->Unit={
        Column(Modifier.width(80.dp).clickable(enabled=!state.busy && !cameraStatus.capturing) {
            if(frozen)state.resumeCamera()
            else if(!permissionGranted)cameraPermission.request()
            else if(!cameraStatus.active)camera.start()
            else camera.capture { result -> result.onSuccess(state::acceptCameraPhoto).onFailure { if(lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED))state.reportError(state.text("Не удалось сделать снимок. Повторите попытку.","Could not take a photo. Try again.")) } }
        }.testTag("camera.capture"),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(4.dp)) {
            Box(Modifier.size(60.dp).border(3.dp,Color.White,CircleShape),contentAlignment=Alignment.Center) {
                if(!frozen && cameraStatus.active)Box(Modifier.size(48.dp).background(Color.White,CircleShape)) else KatIcon("image",Color.White,Modifier.size(26.dp))
            }
            Text(if(frozen)tr("Ещё фото") else if(!cameraStatus.active)tr("Запустить") else tr("Снять"),fontSize=12.sp,fontWeight=FontWeight.SemiBold)
        }
    }
    val galleryButton:@Composable ()->Unit={
        Column(Modifier.width(80.dp).heightIn(min=72.dp).clickable(enabled=!state.busy && !cameraStatus.capturing) { gallery.launch("image/*") }.testTag("camera.gallery"),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center) {
            KatIcon("image",modifier=Modifier.size(26.dp));Text(tr("Галерея"),fontSize=12.sp)
        }
    }
    val languages:@Composable RowScope.()->Unit={
        LanguageButton(state.currentSource,true,Modifier.weight(1f),!state.busy) { open("source") }
        GlyphButton("swap",tr("Поменять языки местами"),"language.swap",!state.busy,size=36) { state.swap() }
        LanguageButton(state.target,false,Modifier.weight(1f),!state.busy) { open("target") }
    }
    val actions:@Composable ()->Unit={
        val ready = state.output.isNotBlank() && !state.busy
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement=Arrangement.SpaceBetween) {
            TextButton(onClick=state::saveCameraToGallery,enabled=ready && !showOriginal, contentPadding=GroupActionPadding,
                modifier=Modifier.align(Alignment.CenterVertically).testTag("camera.save")) { Text(tr("Сохранить")) }
            TextButton(onClick={ showOriginal = !showOriginal }, enabled=ready, contentPadding=PaddingValues(4.dp),
                modifier=Modifier.align(Alignment.CenterVertically).testTag("camera.original")) {
                Text(if (showOriginal) tr("Перевод") else tr("Оригинал"))
            }
            Row(Modifier.align(Alignment.CenterVertically), verticalAlignment=Alignment.CenterVertically) {
                GlyphButton("share",tr("Поделиться снимком"),"camera.share",ready && !showOriginal) {
                    state.exportPicture { shareFile(context,it,"image/png") }
                }
                val readText = tr("Перевод снимка")
                TextButton(onClick={open("cameraText")},enabled=ready, contentPadding=PaddingValues(0.dp),
                    modifier=Modifier.width(48.dp).testTag("camera.text").semantics { contentDescription=readText }) {
                    Text("≡",fontSize=28.sp)
                }
            }
        }
    }
    val status:@Composable ()->Unit={
        if(frozen && state.checkAmounts) Note(tr("Сверьте с оригиналом сумму, валюту, вес или время."))
        if(permissionGranted || frozen || state.busy)Text(if(state.busy)state.status else if(frozen) { state.cameraNotice ?: if(state.output.isBlank())tr("Текст не найден") else tr("Перевод снимка готов") } else if(state.planEnabled)tr("Сделайте или выберите снимок для отправки в ChatGPT.") else state.liveCameraMessage ?: tr("Наведите камеру на текст"),fontSize=12.sp,maxLines=2,modifier=Modifier.testTag("camera.status"))
        if(state.planEnabled && frozen)state.chatNotice?.let { Note(it) }
        if(cameraStatus.error!=null)Text(tr("Камера недоступна. Повторите попытку или откройте галерею.","Camera unavailable. Try again or open the gallery."),fontSize=12.sp,color=Color(0xFFFFB65C),maxLines=2)
        if(!permissionGranted && !frozen)PermissionAccessNotice(tr("Для съёмки разрешите доступ к камере. Галерея доступна без него."),cameraPermission,"camera.permission")
        ErrorText(state)
    }
    val zoomButtons:@Composable ()->Unit={
        listOf(1f,2f).forEach { factor -> TextButton(onClick={zoom=factor;camera.setZoom(factor)},enabled=factor<=cameraStatus.maxZoom,modifier=Modifier.size(44.dp).clip(CircleShape).background(if(zoom==factor)Color.White.copy(alpha=.25f) else Color.Transparent).testTag(if(factor==1f)"camera.zoom1" else "camera.zoom2")) { Text("${factor.toInt()}×",color=Color.White) } }
    }
    // Only the live viewfinder belongs under the toolbars. Keep the entire frozen photo in view.
    val photo: @Composable (Modifier) -> Unit = { frame ->
        state.image?.let {
            ZoomablePicture(it, state.ocrBlocks, state.translatedBlocks, frame.testTag("camera.frozen"), showOriginal)
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black)) {
        val landscape=maxWidth>maxHeight
        if (!frozen) {
            AndroidView(factory={camera.preview},modifier=Modifier.fillMaxSize().testTag("camera.preview").pointerInput(camera) { detectTapGestures { point -> camera.focus(point.x/size.width,point.y/size.height) } })
            state.liveCameraOverlay?.let { Image(it.asImageBitmap(),tr("Перевод"),contentScale=androidx.compose.ui.layout.ContentScale.Crop,modifier=Modifier.fillMaxSize()) }
        }
        if(landscape) {
            Row(Modifier.fillMaxSize().padding(horizontal=12.dp,vertical=8.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f).fillMaxHeight()) {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.Black.copy(alpha=.75f)).padding(4.dp),verticalAlignment=Alignment.CenterVertically) {
                        GlyphButton("close",tr("Закрыть камеру"),"camera.close") { close() };languages()
                        GlyphButton("history",tr("История переводов"),"camera.history") { open("history") }
                        GlyphButton("settings",tr("Настройки распознавания"),"camera.models") { open("ocrModels") }
                    }
                    if (frozen) {
                        Row(Modifier.weight(1f).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            photo(Modifier.weight(1f).fillMaxHeight())
                            Column(Modifier.weight(1f).fillMaxHeight()) {
                                actions()
                                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                                    status()
                                    QuickPlanSwitch(state, locked = cameraStatus.capturing)
                                }
                            }
                        }
                    } else {
                        QuickPlanSwitch(state,locked=cameraStatus.capturing)
                        Spacer(Modifier.weight(1f))
                        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.Black.copy(alpha=.7f)).padding(8.dp),
                            verticalAlignment=Alignment.CenterVertically) { zoomButtons();Column(Modifier.weight(1f)) { status() } }
                    }
                }
                Column(Modifier.width(88.dp).fillMaxHeight().clip(RoundedCornerShape(20.dp)).background(Color.Black.copy(alpha=.7f)),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(20.dp,Alignment.CenterVertically)) { shutter();galleryButton() }
            }
        } else {
            // At large font scales the two control panels can consume the entire portrait photo.
            val compactPhoto = frozen && maxHeight < 480.dp * LocalDensity.current.fontScale
            val compactLive = !frozen && maxHeight < 480.dp * LocalDensity.current.fontScale
            val compactControlsHeight = maxHeight * .40f
            val footer = if (compactPhoto || compactLive) Modifier.heightIn(max=maxHeight * .48f)
                .verticalScroll(rememberScrollState()) else Modifier
            Column(Modifier.fillMaxSize()) {
                Column(Modifier.fillMaxWidth().background(Color.Black.copy(alpha=.75f)).padding(horizontal=14.dp).padding(bottom=10.dp)) {
                    Row(verticalAlignment=Alignment.CenterVertically) {
                        GlyphButton("close",tr("Закрыть камеру"),"camera.close") { close() }
                        Text(tr("Камера"),fontWeight=FontWeight.SemiBold,textAlign=TextAlign.Center,modifier=Modifier.weight(1f))
                        GlyphButton("history",tr("История переводов"),"camera.history") { open("history") }
                        GlyphButton("settings",tr("Настройки распознавания"),"camera.models") { open("ocrModels") }
                    }
                    if(compactLive) {
                        Column(Modifier.fillMaxWidth().heightIn(max=compactControlsHeight)
                            .verticalScroll(rememberScrollState()).testTag("camera.compact.controls")) {
                            QuickPlanSwitch(state,locked=cameraStatus.capturing)
                            LanguagePairControls(state,open,camera=true)
                        }
                    } else {
                        if (!compactPhoto) QuickPlanSwitch(state,locked=cameraStatus.capturing)
                        LanguagePairControls(state,open,camera=true)
                    }
                }
                if (frozen) photo(Modifier.weight(1f).fillMaxWidth()) else Spacer(Modifier.weight(1f))
                Column(Modifier.fillMaxWidth().background(Color.Black.copy(alpha=.8f)).then(footer)
                    .padding(horizontal=20.dp,vertical=10.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    if(frozen && !compactPhoto) Note(tr("Разведите пальцы, чтобы увеличить снимок"))
                    if(!frozen) Row(verticalAlignment=Alignment.CenterVertically) { Text(tr("Коснитесь текста для фокуса"),fontSize=11.sp,modifier=Modifier.weight(1f));zoomButtons() }
                    status()
                    if(frozen)actions()
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.SpaceBetween) { galleryButton();shutter();Spacer(Modifier.width(80.dp)) }
                    if (compactPhoto) {
                        QuickPlanSwitch(state, locked=cameraStatus.capturing)
                        Note(tr("Разведите пальцы, чтобы увеличить снимок"))
                    }
                }
            }
        }
    }
}
@Composable internal fun ZoomablePicture(bitmap:android.graphics.Bitmap,blocks:List<org.openoffline.translator.inference.OcrBlock> = emptyList(),translations:List<String> = emptyList(),modifier:Modifier=Modifier,showOriginal:Boolean=false) {
    var scale by remember(bitmap) { mutableFloatStateOf(1f) }
    var offset by remember(bitmap) { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
    BoxWithConstraints(modifier.clip(androidx.compose.ui.graphics.RectangleShape).pointerInput(bitmap) {
        detectTapGestures(onDoubleTap={scale=if(scale>1f)1f else 2f;offset=androidx.compose.ui.geometry.Offset.Zero})
    }.pointerInput(bitmap) {
        detectTransformGestures { _,pan,zoom,_ -> scale=(scale*zoom).coerceIn(1f,5f);offset=if(scale>1f)offset+pan else androidx.compose.ui.geometry.Offset.Zero }
    },contentAlignment=Alignment.Center) {
        val ratio=bitmap.width.toFloat()/bitmap.height
        val imageWidth=minOf(maxWidth,maxHeight*ratio)
        BoxWithConstraints(Modifier.width(imageWidth).aspectRatio(ratio).graphicsLayer(scaleX=scale,scaleY=scale,translationX=offset.x,translationY=offset.y)) picture@{
            Image(bitmap.asImageBitmap(), if (showOriginal) tr("Оригинал") else tr("Изображение с переводом"),
                modifier=Modifier.fillMaxSize())
            if (showOriginal || translations.isEmpty()) return@picture
            val spaces = remember(blocks) { photoSpaces(blocks) }
            val autoSize = remember { TextAutoSize.StepBased(1.sp, 12.sp, .25.sp) }
            val lineHeight = with(LocalDensity.current) { 15.sp.toDp() }
            blocks.zip(translations).forEachIndexed { index, (block, text) ->
                if (text.isBlank()) return@forEachIndexed
                val border = 1.dp
                val left = (maxWidth * block.left - border).coerceIn(0.dp, maxWidth)
                val space = spaces[index]
                val right = maxWidth * space.right - border * 2
                val bottom = maxHeight * space.bottom - border
                // Shift up into the row gap before reducing the size of a label near the bottom.
                val top = minOf(maxHeight * block.top - border, bottom - lineHeight)
                    .coerceIn(maxHeight * space.top, maxHeight)
                val availableWidth = (maxOf(right, maxWidth * block.right) - left).coerceIn(0.dp, maxWidth - left)
                val availableHeight = (maxOf(bottom, maxHeight * block.bottom) - top).coerceIn(0.dp, maxHeight - top)
                val width = (maxWidth * block.right + border - left).coerceIn(0.dp, availableWidth)
                val height = (maxHeight * block.bottom + border - top).coerceIn(0.dp, availableHeight)
                BasicText(text, style=TextStyle(color=Color.Black, fontSize=12.sp), autoSize=autoSize,
                    maxLines=if (singlePhotoWord(text)) 1 else Int.MAX_VALUE,
                    modifier=Modifier.absoluteOffset(left, top)
                        .widthIn(min=width, max=availableWidth).width(IntrinsicSize.Max)
                        .heightIn(min=height, max=availableHeight).background(Color.White).padding(border))
            }
        }
    }
}
/** Compact progress while the translation grows in place, so the text stays visible. */
@Composable private fun StreamingBar(state:TranslatorState) {
    BackHandler { state.cancel() }
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing),contentAlignment=Alignment.BottomCenter) {
        Row(Modifier.padding(16.dp).widthIn(max=560.dp).fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Color(0xFF2C2C2E)).padding(horizontal=16.dp,vertical=8.dp).testTag("processing.streaming"),verticalAlignment=Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(20.dp),color=KatAccent,strokeWidth=2.dp)
            Spacer(Modifier.width(12.dp))
            Text(state.status,color=Color.White,fontSize=15.sp,maxLines=1,modifier=Modifier.weight(1f).testTag("processing.status"))
            TextButton(onClick=state::cancel,modifier=Modifier.testTag("processing.cancel")) { Text(tr("Отменить"),fontSize=16.sp) }
        }
    }
}
@Composable internal fun Processing(state:TranslatorState,checkingPackages:Boolean=false) {
    BackHandler { if(!checkingPackages)state.cancel() }
    val focus=LocalFocusManager.current;val keyboard=LocalSoftwareKeyboardController.current
    LaunchedEffect(Unit) { focus.clearFocus(force=true);keyboard?.hide() }
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black).testTag("processing.overlay")) {
    val viewportHeight=maxHeight
    val preparation=checkingPackages || state.preparingModel
    Box(Modifier.matchParentSize().pointerInput(Unit) { detectTapGestures {} })
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).heightIn(min=viewportHeight).padding(24.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center) {
        if(preparation) {
            KatPreparation(
                checkingPackages, state.status, state.verificationProgress,
                compact = viewportHeight < 450.dp || LocalDensity.current.fontScale > 1.45f
            )
        } else {
            CircularProgressIndicator(color=KatAccent)
            Spacer(Modifier.height(20.dp))
            Text(state.status,color=Color.White,fontSize=20.sp,fontWeight=FontWeight.SemiBold,modifier=Modifier.testTag("processing.status"))
        }
        if(!preparation && state.segmentCount>1)LinearProgressIndicator(progress={state.segmentIndex.toFloat()/state.segmentCount},modifier=Modifier.fillMaxWidth().padding(vertical=16.dp))
        if(!checkingPackages)TextButton(onClick=state::cancel,modifier=Modifier.clip(CircleShape).background(KatAccent.copy(alpha=.12f)).testTag("processing.cancel")) { Text(tr("Отменить"),fontSize=17.sp,modifier=Modifier.padding(horizontal=16.dp)) }
    }
    }
}
