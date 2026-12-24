package org.openoffline.translator.android.updates

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.openoffline.translator.android.Group
import org.openoffline.translator.android.Grouped
import org.openoffline.translator.android.KatAccent
import org.openoffline.translator.android.Note
import org.openoffline.translator.android.LocalUiLanguage
import org.openoffline.translator.android.Status
import org.openoffline.translator.android.ToggleRow
import org.openoffline.translator.android.tr

@Composable internal fun AppUpdateBadge(): String {
    val update = UpdateController.get(LocalContext.current)
    return if (update.enabled && update.state.phase in setOf(UpdatePhase.Available, UpdatePhase.Downloading, UpdatePhase.Verifying, UpdatePhase.Ready))
        tr("Доступно обновление") else ""
}

/** Nonmodal, dismissible offer shown only on the ordinary idle workspace. */
@Composable internal fun AppUpdateOffer(openDetails: () -> Unit) {
    val update = UpdateController.get(LocalContext.current)
    if (!update.enabled || !update.foregroundVisible) return
    val release = update.offer ?: return
    LaunchedEffect(release.versionCode) { update.offerShown(release.versionCode) }
    UpdateOfferContent(release,
        { update.dismissOffer(release.versionCode); openDetails() },
        { update.dismissOffer(release.versionCode) })
}

@Composable internal fun UpdateOfferContent(release: UpdateRelease, details: () -> Unit, later: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
        .clip(RoundedCornerShape(12.dp)).background(Grouped).padding(horizontal = 12.dp, vertical = 4.dp)
        .testTag("updates.offer")) {
        Text(tr("Доступна версия Kat %@", null, release.version), color = KatAccent, fontSize = 14.sp)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            TextButton(onClick = details, modifier = Modifier.testTag("updates.offer.details")) { Text(tr("Подробнее")) }
            TextButton(onClick = later, modifier = Modifier.testTag("updates.offer.later")) { Text(tr("Позже")) }
        }
    }
}

@Composable internal fun AppUpdateSettings() {
    val context = LocalContext.current
    val updater = UpdateController.get(context)
    if (!updater.enabled) return
    DisposableEffect(updater, context) {
        updater.updatePageVisible(context, true)
        onDispose { updater.updatePageVisible(context, false) }
    }
    UpdateSettingsContent(updater.state, updater.automatic, updater::changeAutomatic, updater::check,
        updater::download, { updater.install(context) }, { updater.confirm(context) }, updater::cancel)
}

/** The actual settings controls; callbacks are supplied by the production updater or an isolated UI fixture. */
@Composable internal fun UpdateSettingsContent(
    state: UpdateState, automatic: Boolean, setAutomatic: (Boolean) -> Unit, check: () -> Unit,
    download: () -> Unit, install: () -> Unit, confirm: () -> Unit, cancel: () -> Unit
) {
    val release = state.release
    Group(tr("Обновления приложения")) {
        ToggleRow(tr("Проверять обновления при запуске"), automatic, tag = "updates.automatic", action = setAutomatic)
        Note(tr("Проверка включена по умолчанию, не чаще раза в сутки при открытии Kat. Повторное предложение этой версии — не раньше чем через 7 дней. Загрузка и установка — по вашему выбору."))
        if (state.phase in setOf(UpdatePhase.Idle, UpdatePhase.UpToDate, UpdatePhase.Incompatible, UpdatePhase.Available, UpdatePhase.Failed)) {
            TextButton(onClick = check, modifier = Modifier.testTag("updates.check")) {
                Text(tr("Проверить обновления"))
            }
        }
        if (release != null && state.phase !in setOf(UpdatePhase.UpToDate, UpdatePhase.Idle)) {
            Status(tr("Новая версия %@ (%@)", null, release.version, release.versionCode))
            Note(tr("Размер загрузки: %@ МБ", null, (release.size + 999_999) / 1_000_000))
            val notes = release.note(LocalUiLanguage.current)
            if (notes.isNotEmpty()) {
                Text(tr("Что нового"), modifier = Modifier.testTag("updates.notesTitle"))
                Note(notes) // Plain Compose text, never an HTML/Markdown renderer, URL handler or WebView.
            }
        }
        when (state.phase) {
            UpdatePhase.Idle -> Unit
            UpdatePhase.Checking -> Note(tr("Проверяем обновления…"))
            UpdatePhase.UpToDate -> Status(tr("У вас последняя версия."))
            UpdatePhase.Incompatible -> Note(tr("Эта версия не подходит для устройства."))
            UpdatePhase.Available, UpdatePhase.Failed -> if (release != null) {
                TextButton(onClick = download, modifier = Modifier.testTag("updates.download")) {
                    Text(tr("Скачать обновление"))
                }
            }
            UpdatePhase.Downloading -> {
                val fraction = if (release == null) 0f else (state.downloaded.toDouble() / release.size).toFloat().coerceIn(0f, 1f)
                Note(tr("Скачиваем обновление: %@%", null, (fraction * 100).toInt()))
                LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth())
            }
            UpdatePhase.Verifying -> Note(tr("Проверяем скачанное обновление…"))
            UpdatePhase.Ready -> {
                Note(tr("Скачано и проверено. Установка сохранит настройки, модели и историю."))
                TextButton(onClick = install, modifier = Modifier.testTag("updates.install")) {
                    Text(tr("Установить обновление"))
                }
            }
            UpdatePhase.Preparing -> Note(tr("Подготовка установки…"))
            UpdatePhase.AwaitingConfirmation -> {
                if (state.confirmationReady) {
                    Note(tr("Подтвердите установку в системном окне Android."))
                    TextButton(onClick = confirm, modifier = Modifier.testTag("updates.confirm")) {
                        Text(tr("Продолжить установку в Android"))
                    }
                } else {
                    Note(tr("Ожидаем подтверждение установки. Если окно не появилось, отмените и повторите попытку."))
                }
            }
            UpdatePhase.Installing -> Note(tr("Установка передана Android."))
            UpdatePhase.Cancelling -> Note(tr("Отмена…"))
        }
        if (state.phase in setOf(UpdatePhase.Checking, UpdatePhase.Downloading, UpdatePhase.Verifying, UpdatePhase.Preparing, UpdatePhase.AwaitingConfirmation, UpdatePhase.Ready)) {
            TextButton(onClick = cancel, modifier = Modifier.testTag("updates.cancel")) {
                Text(if (state.phase == UpdatePhase.Ready) tr("Удалить скачанный файл") else tr("Отменить"))
            }
        }
        state.failure?.let { problem ->
            val message = when (problem) {
                UpdateFailure.Network -> tr("Не удалось проверить или скачать обновление. Повторите попытку.")
                UpdateFailure.Integrity -> tr("Не удалось проверить целостность или подпись обновления. Установка заблокирована.")
                UpdateFailure.Storage -> tr("Недостаточно места для скачивания и установки обновления.")
                UpdateFailure.Install -> tr("Не удалось завершить установку. Повторите попытку.")
                UpdateFailure.Permission -> tr("Разрешите Kat устанавливать приложения в настройках Android, затем снова нажмите «Установить обновление».")
            }
            Status(message, Color(0xFFFF6961))
        }
    }
}
