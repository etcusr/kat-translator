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
import org.openoffline.translator.inference.NoSpeechDetected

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
        @Volatile var mic: PcmRecorder? = null
        var trimmed = false // inference executor only
        @Volatile var stopping = false
        val cuts = KatImeSpeechCuts()
        val transcript = KatImeTranscript()
        var busy = false
        var processed = 0
        var total: Int? = null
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

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        val current = active ?: return
        if (!inference.isShutdown) inference.execute {
            if (active === current) {
                current.trimmed = true
                current.engine?.trimMemory()
            }
        }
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
        recording.execute { previous.mic?.discard(); previous.mic = null }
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
        if (mode == Mode.VOICE) listen(action) else translate(action, snapshot.text)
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
        return engine ?: KatImeEngine(application).also {
            engine = it
            check(active === this)
            if (trimmed) it.trimMemory()
        }
    }

    private fun listen(action: Action) {
        keyboard?.listening()
        recording.execute {
            if (active !== action) return@execute
            try {
                val recorder = PcmRecorder(speechDetector(application).path, KatImeDictation.MAX_SECONDS, action.cuts::frame)
                action.mic = recorder
                if (active !== action || action.stopping) return@execute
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
        if (action.stopping) return
        val recorder = action.mic ?: return
        if (recorder.failure != null) return problem("Не удалось начать запись. Проверьте микрофон.")
        val elapsed = SystemClock.elapsedRealtime() - action.started
        if (!recorder.isRecording || KatImeDictation.expired(elapsed)) {
            stopVoice()
            return
        }
        keyboard?.progress((elapsed / 1000).toInt())
        pump(action)
        action.display(220) { tick(action) }
    }

    internal fun stopVoice() {
        val action = active ?: return
        if (action.stopping) return
        action.stopping = true
        keyboard?.recognizing()
        // Stop the microphone independently of any running ASR or translation.
        // Leave the worker alive so a completed block cannot be lost at Stop.
        recording.execute {
            val mic = action.mic ?: return@execute
            try {
                mic.finishCapture()
                check(mic.failure == null)
                val total = mic.sampleCount
                action.cuts.finish(total)
                action.display {
                    action.total = total
                    pump(action)
                }
            } catch (_: Exception) {
                action.display { problem("Не удалось начать запись. Проверьте микрофон.") }
            }
        }
    }

    /** At most one job is submitted. Backpressure costs only integer offsets. */
    private fun pump(action: Action) {
        if (active !== action || action.busy || (action.stopping && action.total == null)) return
        val recorder = action.mic ?: return
        val part = action.cuts.next()
        if (part == null && !(action.stopping && action.transcript.hasTail)) {
            if (action.stopping) finishVoice(action)
            return
        }
        action.total?.let { keyboard?.processed(action.processed, it) }
        action.busy = true
        inference.execute {
            if (active !== action) return@execute
            try {
                val engine = action.engine()
                if (part?.draft == true) {
                    val audio = recorder.snapshot(part.start, part.end)
                    val draft = try { engine.transcribe(audio, partial = true) } catch (_: Exception) { "" }
                    if (draft.isNotBlank()) {
                        val original = action.transcript.original
                        action.display {
                            if (!action.stopping) keyboard?.draft(original, draft)
                        }
                    }
                } else {
                    val delta = if (part == null) action.transcript.flush() else {
                        val audio = recorder.snapshot(part.start, part.end)
                        val recognized = if (!part.hasSignal(audio)) "" else try {
                            engine.transcribe(if (audio.size < 3200) audio.copyOf(3200) else audio, partial = false)
                        } catch (e: NoSpeechDetected) {
                            ""
                        }
                        action.transcript.accept(recognized, part.overlap, engine.reviewRequired)
                    }
                    val original = action.transcript.original
                    if (original.isNotBlank()) action.display { keyboard?.liveOriginal(original) }
                    if (action.transcript.reviewRequired) {
                        action.display { keyboard?.liveTranslation(null, reviewRequired = true) }
                    } else if (delta.isNotBlank() && !action.transcript.translationFailed && active === action) {
                        val answer = try { engine.translate(delta, fromVoice = true) } catch (_: Exception) { null }
                        action.transcript.translated(answer)
                        val text = action.transcript.translation
                        action.display { keyboard?.liveTranslation(text) }
                    }
                }
                action.display {
                    if (part != null && !part.draft) action.processed = part.end
                    action.busy = false
                    pump(action)
                }
            } catch (_: Exception) {
                action.display { problem("Не удалось распознать речь. Проверьте модель в Kat.") }
            }
        }
    }

    private fun finishVoice(action: Action) {
        val text = action.transcript.original
        val engine = action.engine
        if (text.isBlank() || engine == null) return problem("Нет речи. Попробуйте ещё раз.")
        val translation = action.transcript.translation
        recording.execute { action.mic?.discard() }
        inference.execute { engine.close() }
        action.engine = null
        keyboard?.results(text, engine.sourceCode, engine.targetCode, true, translation,
            when {
                action.transcript.reviewRequired -> "Проверьте распознанный текст. Перевод приостановлен."
                translation == null -> "Не удалось перевести. Проверьте модель в Kat."
                else -> null
            }, checkAmounts = engine.checkAmounts)
    }

    private fun translate(action: Action, text: String) {
        val prefs = getSharedPreferences("kat", MODE_PRIVATE)
        val (from, to) = KatImeLanguages.direction(prefs, text, false)
        keyboard?.results(text, from, to, false)
        inference.execute {
            try {
                val engine = action.engine()
                val translated = engine.translate(text, false)
                val target = engine.targetCode
                action.display {
                    val preview = editor?.forPreview(translated) ?: return@display
                    keyboard?.results(text, engine.sourceCode, target, false, translation = preview,
                        checkAmounts = engine.checkAmounts)
                }
            } catch (_: Exception) {
                action.display {
                    val message = "Не удалось перевести. Проверьте модель в Kat."
                    keyboard?.results(text, from, to, false, error = message)
                }
            }
        }
    }
}
