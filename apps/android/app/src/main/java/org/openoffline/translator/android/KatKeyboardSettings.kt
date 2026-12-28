package org.openoffline.translator.android

import android.Manifest
import android.content.Intent
import android.content.SharedPreferences
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import org.openoffline.translator.android.packages.PackageCategory
import org.openoffline.translator.android.packages.RecognitionRouting
import org.openoffline.translator.inference.IndexLanguage
import org.openoffline.translator.inference.IndexLanguages

@Composable internal fun KatKeyboardSettings(state: TranslatorState, openModels: () -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val manager = remember(context) { context.getSystemService(InputMethodManager::class.java) }
    val microphone = rememberRuntimePermission(Manifest.permission.RECORD_AUDIO)
    var enabled by remember(context) { mutableStateOf(false) }
    var settingsUnavailable by remember { mutableStateOf(false) }

    // Android controls both enabling and selecting an IME. Refresh on return without opening the picker.
    DisposableEffect(lifecycle, context) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                enabled = manager?.enabledInputMethodList?.any {
                    it.packageName == context.packageName && it.serviceName == KatInputMethodService::class.java.name
                } == true
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    KeyboardPreferences(state, openModels)

    Group("") {
        Note(tr("Как и любая клавиатура, Kat имеет доступ к тому, что вы вводите. Для перевода Kat читает выделение или весь черновик только по нажатию. В полях пароля диктовка и перевод отключены."))
        if (enabled) {
            Status(tr("Клавиатура Kat включена"))
            Note(tr("Выберите Kat для ввода в чате. Чтобы вернуться к привычной клавиатуре, выберите её в том же списке."))
            Pill(tr("Выбрать клавиатуру"), "keyboard.pick") { manager?.showInputMethodPicker() }
        } else {
            Text(tr("Включите Kat в настройках клавиатур Android и вернитесь сюда."))
            Pill(tr("Включить Kat в Android"), "keyboard.enable") {
                settingsUnavailable = runCatching {
                    context.startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
                }.isFailure
            }
            if (settingsUnavailable) Note(tr("Откройте настройки клавиатуры вручную в настройках Android."))
        }
    }
    if (microphone.granted) {
        Group("") { SettingRow(tr("Микрофон для диктовки"), tr("Доступ разрешён")) }
    } else {
        PermissionAccessNotice(tr("Микрофон нужен только для диктовки. Набирать и переводить текст можно без него."), microphone, "keyboard.microphone")
    }
}

private fun SharedPreferences.savedPair(fallback: DialogPair): DialogPair {
    val source = getString("ime.source", null)
    val target = getString("ime.target", null)
    return if (source != null && target != null && source != target &&
        source in IndexLanguages.byId && target in IndexLanguages.byId) DialogPair(source, target)
    else if (fallback.first in IndexLanguages.byId && fallback.second in IndexLanguages.byId) fallback
    else DialogPair("ru", "en") // Kat can also use languages that are only available online.
}

@Composable
private fun KeyboardPreferences(state: TranslatorState, openModels: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences("kat", 0) }
    var layouts by remember { mutableStateOf(KatLayouts.enabled(prefs)) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var haptics by remember { mutableStateOf(prefs.getBoolean("ime.haptics", true)) }
    var custom by remember { mutableStateOf(prefs.getBoolean("ime.customPair", false)) }
    var pair by remember { mutableStateOf(KatImeLanguages.pair(prefs)) }
    var voice by remember { mutableStateOf(KatImeLanguages.voice(prefs)) }

    Group("") {
        Column(Modifier.fillMaxWidth().clickable(role = Role.Button) { expanded = !expanded }
            .testTag("keyboard.layouts").padding(vertical = 4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(tr("Языки клавиатуры"), fontSize = KatType.settingsLabel, modifier = Modifier.weight(1f))
                KatIcon("next", Muted, Modifier.size(14.dp).rotate(if (expanded) 90f else 0f))
            }
            Text(layouts.joinToString(" · ") { it.name }, color = KatAccent, fontSize = KatType.settingsValue)
        }
        if (expanded) {
            Note(tr("Проведите по пробелу влево или вправо, чтобы сменить раскладку. Порядок зависит от того, в какой последовательности вы включили языки."))
            Column {
                for (layout in KatLayouts.all) {
                    val checked = layout in layouts
                    ToggleRow(layout.name, checked, enabled = !checked || layouts.size > 1,
                        tag = "keyboard.layout." + layout.code) { on ->
                        val next = if (on) layouts + layout else layouts - layout
                        KatLayouts.saveEnabled(prefs, next.map { it.code })
                        layouts = KatLayouts.enabled(prefs)
                    }
                }
            }
        }
        ToggleRow(tr("Виброотклик при нажатии"), haptics, tag = "keyboard.haptics") { on ->
            haptics = on
            prefs.edit { putBoolean("ime.haptics", on) }
        }
    }

    fun savePair(next: DialogPair) {
        prefs.edit {
            putString("ime.source", next.first)
            putString("ime.target", next.second)
            putBoolean("ime.customPair", true)
        }
        pair = next
    }

    val catalog = state.packages.catalog
    val choice = state.setupRecognizer
    val speech = remember(catalog, choice) {
        val fixedId = when {
            choice == "whisper" -> RecognitionRouting.requiredId("auto")
            choice !in RecognitionRouting.preferences -> choice
            else -> null
        }
        if (choice == "system") IndexLanguages.all
        else IndexLanguages.all.filter { language ->
            catalog.any { pack ->
                pack.category == PackageCategory.RECOGNITION && pack.unavailableReason == null &&
                    (fixedId == null || fixedId == pack.id) && pack.supports(language.id)
            }
        }
    }
    Group(tr("Диктовка и перевод")) {
        KeyboardLanguageRow(tr("Язык диктовки"), "keyboard.voice", voice, speech) { id ->
            voice = id
            prefs.edit { putString("ime.voice", id) }
        }
        ToggleRow(tr("Отдельная пара для перевода"), custom, tag = "keyboard.customPair") { on ->
            if (on) savePair(prefs.savedPair(pair))
            else {
                prefs.edit { putBoolean("ime.customPair", false) }
                pair = KatImeLanguages.pair(prefs)
            }
            custom = on
        }
        if (custom) {
            KeyboardLanguageRow(tr("С языка"), "keyboard.source", pair.first) { id ->
                savePair(DialogPair(id, if (id == pair.second) pair.first else pair.second))
            }
            KeyboardLanguageRow(tr("На язык"), "keyboard.target", pair.second) { id ->
                savePair(DialogPair(if (id == pair.first) pair.second else pair.first, id))
            }
        } else {
            Note(tr("Как в Kat") + " · " + languageName(pair.first) + " → " + languageName(pair.second))
        }
        Note(tr("Клавиатура работает на устройстве. Для диктовки и перевода скачайте в Kat модели выбранных языков."))
        TextButton(contentPadding = GroupActionPadding, onClick = openModels, modifier = Modifier.testTag("keyboard.models")) {
            Text(tr("Модели"), color = KatAccent)
        }
    }
}

@Composable
private fun KeyboardLanguageRow(
    title: String, tag: String, selected: String,
    languages: List<IndexLanguage> = IndexLanguages.all, choose: (String) -> Unit
) {
    var open by rememberSaveable { mutableStateOf(false) }
    Box(Modifier.testTag(tag)) {
        SettingRow(title, languageName(selected)) { open = true }
    }
    if (!open) return
    val ui = LocalUiLanguage.current
    val index = remember(languages, ui) {
        LanguagePickerIndexCache.index(languages, ui, LanguagePickerIndex.Order.LOCALIZED)
    }
    var query by rememberSaveable { mutableStateOf("") }
    val rows = remember(index, query) { index.matches(query) }
    AlertDialog(
        onDismissRequest = { open = false },
        title = { Text(title, fontSize = KatType.sectionTitle) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(query, { query = it }, singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag(tag + ".search"),
                    placeholder = { Text(tr("Название или код языка")) })
                if (rows.isEmpty()) Note(tr("Язык не найден"))
                else key(query) {
                    LazyColumn(Modifier.heightIn(max = 320.dp)) {
                        items(rows, key = { it.id }) { row ->
                            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                                .selectable(row.id == selected, role = Role.RadioButton) {
                                    choose(row.id)
                                    open = false
                                }.testTag("keyboard.language." + row.id),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                LanguageFlag(row.id, tag + ".flag." + row.id)
                                Text(row.title, fontSize = KatType.settingsLabel, modifier = Modifier.weight(1f))
                                if (row.id == selected) KatIcon("check", KatAccent, Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { open = false }) { Text(tr("Закрыть")) } }
    )
}
