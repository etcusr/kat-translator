package org.openoffline.translator.android

import android.Manifest
import android.content.Intent
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner

@Composable internal fun KatKeyboardSettings(openModels: () -> Unit) {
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
    Group(tr("Диктовка и перевод")) {
        Note(tr("Клавиатура работает на устройстве. Скачайте в Kat модели распознавания речи и перевода. Выберите язык перевода на главном экране Kat."))
        TextButton(contentPadding = GroupActionPadding, onClick = openModels, modifier = Modifier.testTag("keyboard.models")) {
            Text(tr("Модели"), color = KatAccent)
        }
        Note(tr("Проведите по пробелу влево или вправо, чтобы сменить русскую раскладку на английскую и обратно. Язык перевода останется прежним."))
        Note(tr("Нажмите на оригинал или перевод, чтобы вставить его в чат. Сообщение отправляете вы."))
    }
}
