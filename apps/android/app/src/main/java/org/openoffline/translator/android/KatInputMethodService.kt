package org.openoffline.translator.android

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.inputmethodservice.InputMethodService
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.InputType
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import java.util.concurrent.Executors
import org.openoffline.translator.android.KatImeEditor.Mode
import org.openoffline.translator.inference.PcmRecorder

internal object KatImeDictation {
    const val MAX_SECONDS = 10 * 60

    fun expired(elapsedMillis: Long) = elapsedMillis >= MAX_SECONDS * 1000L

    fun elapsed(seconds: Int): String =
        "${seconds / 60}:" + (seconds % 60).toString().padStart(2, '0')
}

class KatInputMethodService : InputMethodService() {
    private val ui = Handler(Looper.getMainLooper())
    private val recording = Executors.newSingleThreadExecutor()
    private val inference = Executors.newSingleThreadExecutor()
    private var keyboard: KatKeyboardView? = null
    private var selected = false

    // Only the main thread touches the editor. A fresh identity invalidates all posted work.
    private var editor: KatImeEditor? = null
    @Volatile private var active: Action? = null

    private class Action {
        @Volatile var engine: KatImeEngine? = null
        var mic: PcmRecorder? = null
        var previewBusy = false
        var lastPreview = 0
        var started = 0L
    }

    override fun onEvaluateFullscreenMode() = false

    override fun onCreateInputView(): View {
        clearAction()
        return KatKeyboardView(this).also { keyboard = it }
    }

    override fun onStartInput(attribute: EditorInfo?, restarting: Boolean) {
        clearAction()
        super.onStartInput(attribute, restarting)
        selected = attribute != null && attribute.initialSelStart >= 0 &&
            attribute.initialSelEnd >= 0 && attribute.initialSelStart != attribute.initialSelEnd
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        cancelAction()
    }

    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int, newSelEnd: Int,
                                   candidatesStart: Int, candidatesEnd: Int) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        selected = newSelStart >= 0 && newSelEnd >= 0 && newSelStart != newSelEnd
        keyboard?.showSelection(selected)
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        clearAction()
        super.onFinishInputView(finishingInput)
    }

    override fun onWindowHidden() {
        clearAction()
        super.onWindowHidden()
    }

    override fun onFinishInput() {
        clearAction()
        super.onFinishInput()
    }

    override fun onDestroy() {
        clearAction()
        keyboard = null
        recording.shutdown()
        inference.shutdown()
        super.onDestroy()
    }

    internal fun type(value: String) {
        currentInputConnection?.commitText(value, 1)
    }

    internal fun erase() {
        val connection = currentInputConnection ?: return
        if (selected) connection.commitText("", 1)
        else connection.deleteSurroundingTextInCodePoints(1, 0)
    }

    internal fun newline() {
        val type = currentInputEditorInfo?.inputType ?: return
        if (type and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0) type("\n")
        else requestHideSelf(0)
    }

    internal fun settings() {
        startActivity(Intent(this, KatKeyboardSettingsActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP))
    }

    internal fun previous() {
        if (!switchToPreviousInputMethod()) picker()
    }

    internal fun picker() {
        getSystemService(InputMethodManager::class.java).showInputMethodPicker()
    }

    private fun allowed() = KatImeEditor.supports(currentInputEditorInfo)

    private fun clearAction() {
        val previous = active
        active = null
        editor = null
        keyboard?.reset()
        if (previous == null) return
        ui.removeCallbacksAndMessages(previous)
        previous.mic?.let { recorder -> recording.execute { recorder.close() } }
        previous.mic = null
        previous.engine?.cancel()
        inference.execute { previous.engine?.close(); previous.engine = null }
    }

    internal fun cancelAction() {
        clearAction()
        keyboard?.keyboard(allowed(), selected)
    }

    private fun problem(reason: String) {
        clearAction()
        keyboard?.problem(reason)
    }

    internal fun begin(mode: Mode) {
        if (active != null || !allowed()) return
        if (mode == Mode.VOICE && checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return problem("Дайте доступ к микрофону в Kat → Настройки → Клавиатура Kat.")
        }
        val snapshot = KatImeEditor.capture(currentInputConnection, mode)
            ?: return problem(if (mode == Mode.VOICE) "Поле изменилось или недоступно. Попробуйте ещё раз."
                else "Нет текста. Проверьте выделение или длину черновика (до 4096 знаков).")
        editor = snapshot
        val action = Action()
        active = action
        if (mode == Mode.VOICE) listen(action) else translate(action, snapshot.text, false)
    }

    internal fun applyResult(value: String) {
        val accepted = allowed() && editor?.commit(currentInputConnection, value) == true
        if (accepted) cancelAction() else problem("Поле изменилось или недоступно. Попробуйте ещё раз.")
    }

    private fun Action.display(delay: Long = 0L, block: () -> Unit) {
        ui.postDelayed({ if (active === this) block() }, this, delay)
    }

    // Only invoked on the inference executor. The engine is shared by previews and final decoding.
    private fun Action.engine(): KatImeEngine {
        check(active === this)
        return engine ?: KatImeEngine(application).also { engine = it; check(active === this) }
    }

    private fun listen(action: Action) {
        keyboard?.listening()
        val recorder = PcmRecorder(maxSeconds = KatImeDictation.MAX_SECONDS)
        action.mic = recorder
        recording.execute {
            if (active !== action) return@execute
            try {
                recorder.start()
                action.display {
                    action.started = SystemClock.elapsedRealtime()
                    tick(action)
                }
            } catch (_: Exception) {
                action.display { problem("Не удалось начать запись. Проверьте микрофон.") }
            }
        }
    }

    private fun tick(action: Action) {
        val recorder = action.mic ?: return
        if (recorder.failure != null) return problem("Не удалось начать запись. Проверьте микрофон.")
        val elapsed = SystemClock.elapsedRealtime() - action.started
        if (!recorder.isRecording || KatImeDictation.expired(elapsed)) {
            stopVoice()
            return
        }
        val seconds = (elapsed / 1000).toInt()
        keyboard?.progress(seconds, null)
        val end = recorder.sampleCount
        if (!action.previewBusy && end - action.lastPreview >= 16_000) {
            action.previewBusy = true
            action.lastPreview = end
            inference.execute {
                // At most one preview in flight. A slow model skips frames instead of accumulating work.
                val partial = try {
                    val audio = recorder.snapshot(maxOf(0, end - 8 * 16_000), end)
                    action.engine().transcribe(audio, partial = true)
                } catch (_: Exception) { null } // Stop can discard this interval before it is read.
                action.display {
                    action.previewBusy = false
                    if (action.mic === recorder) keyboard?.progress(((SystemClock.elapsedRealtime() - action.started) / 1000).toInt(), partial)
                }
            }
        }
        action.display(220) { tick(action) }
    }

    internal fun stopVoice() {
        val action = active ?: return
        val mic = action.mic ?: return
        action.mic = null
        keyboard?.recognizing()
        action.engine?.cancel()
        recording.execute {
            val samples = try { mic.stop() } catch (_: Exception) { null }
            action.display {
                if (samples == null || mic.failure != null) problem("Не удалось начать запись. Проверьте микрофон.")
                else if (samples.size < 3200 || samples.none { kotlin.math.abs(it) > 0.001f }) problem("Нет речи. Попробуйте ещё раз.")
                else recognize(action, samples)
            }
        }
    }

    private fun recognize(action: Action, samples: FloatArray) {
        inference.execute {
            try {
                val text = action.engine().transcribe(samples, partial = false)
                action.display {
                    if (text.isBlank()) problem("Нет речи. Попробуйте ещё раз.")
                    else translate(action, text, true)
                }
            } catch (_: Exception) {
                action.display { problem("Не удалось распознать речь. Проверьте модель в Kat.") }
            }
        }
    }

    private fun translate(action: Action, text: String, fromVoice: Boolean) {
        val prefs = getSharedPreferences("kat", MODE_PRIVATE)
        val (from, to) = KatImeLanguages.direction(prefs, text, fromVoice)
        keyboard?.results(text, from, to, fromVoice)
        inference.execute {
            try {
                val engine = action.engine()
                val translated = engine.translate(text, fromVoice)
                val target = engine.targetCode
                action.display {
                    val preview = editor?.forPreview(translated) ?: return@display
                    keyboard?.results(text, engine.sourceCode, target, fromVoice, translation = preview)
                }
            } catch (_: Exception) {
                action.display {
                    val message = "Не удалось перевести. Проверьте модель в Kat."
                    keyboard?.results(text, from, to, fromVoice, error = message)
                }
            }
        }
    }
}
