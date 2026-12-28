package org.openoffline.translator.android

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.os.LocaleList
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowInsets
import androidx.core.content.edit
import androidx.core.content.res.ResourcesCompat
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import kotlin.math.roundToInt
import org.openoffline.translator.android.KatImeEditor.Mode

/** This window only holds presentation state. The service owns the active editor and recording. */
@SuppressLint("ViewConstructor", "SetTextI18n")
internal class KatKeyboardView(private val ime: KatInputMethodService) : LinearLayout(ime) {
    private val prefs = ime.getSharedPreferences("kat", Context.MODE_PRIVATE)
    private val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
    private val rowHeight = if (landscape) 39 else 51
    private val barHeight = if (landscape) 40 else 49
    private val accent = 0xffc9fa33.toInt()
    private val ink = 0xff111214.toInt()
    private val white = 0xfff6f7fa.toInt()
    private val secondary = 0xff25262a.toInt()
    private val regular = 0xff36383e.toInt()
    private val dim = 0xffb4b6bf.toInt()
    private var russian = prefs.getBoolean("ime.russian", true)
    private var symbols = false
    private var shift = false
    private var caps = false
    private var language = "ru"
    private val bar = LinearLayout(ime)
    private val panel = LinearLayout(ime).apply { orientation = VERTICAL }
    private var selection: View? = null
    private var timer: TextView? = null
    private var preview: TextView? = null
    private var repeating: View? = null

    init {
        orientation = VERTICAL
        layoutDirection = LAYOUT_DIRECTION_LTR
        setBackgroundColor(ink)
        setPadding(dp(3), dp(3), dp(3), dp(5))
        // Edge-to-edge IME windows can extend behind the system navigation buttons.
        setOnApplyWindowInsetsListener { _, insets ->
            val bars = insets.getInsets(WindowInsets.Type.navigationBars() or WindowInsets.Type.displayCutout())
            setPadding(dp(3) + bars.left, dp(3), dp(3) + bars.right, dp(5) + bars.bottom)
            insets
        }
        importantForAutofill = IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        importantForContentCapture = IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS
        addView(bar, LayoutParams(-1, dp(barHeight)))
        addView(panel, LayoutParams(-1, dp(4 * rowHeight)))
    }

    private fun tr(value: String) = UiStrings.text(value, language = language)
    private fun dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()

    private fun backgroundFor(color: Int): StateListDrawable {
        fun shape(fill: Int) = GradientDrawable().apply {
            cornerRadius = dp(9).toFloat()
            setColor(fill)
        }
        return StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_pressed), shape(if (color == accent) 0xffa5cc35.toInt() else 0xff555960.toInt()))
            addState(intArrayOf(), shape(color))
        }
    }

    private fun LinearLayout.key(
        title: String, weight: Float = 1f, fill: Int = regular, size: Int = 20,
        icon: Int = 0, description: String = title, action: () -> Unit
    ) = TextView(ime).also { button ->
        button.apply {
            text = title
            gravity = Gravity.CENTER
            setTextColor(if (fill == accent) ink else white)
            if (size <= 15 || fill == accent) typeface = Typeface.DEFAULT_BOLD
            includeFontPadding = false
            maxLines = 1
            setAutoSizeTextTypeUniformWithConfiguration(9, size, 1, TypedValue.COMPLEX_UNIT_SP)
            background = backgroundFor(fill)
            contentDescription = description
            if (icon != 0) {
                val glyph = ResourcesCompat.getDrawable(resources, icon, context.theme)!!.mutate()
                glyph.setTint(currentTextColor)
                setCompoundDrawablesWithIntrinsicBounds(glyph, null, null, null)
                setPaddingRelative(dp(8), 0, dp(3), 0)
            }
            isFocusable = true
            setOnClickListener { action() }
        }
        addView(button, LayoutParams(0, -1, weight).apply { setMargins(dp(2), dp(3), dp(2), dp(3)) })
    }

    private fun LinearLayout.icon(id: Int, label: String, weight: Float = 1.3f, color: Int = secondary, onClick: () -> Unit): TextView {
        return key("", weight, color, description = tr(label), action = onClick).apply {
            // Centre the glyph even on narrow Russian rows.
            val glyph = ResourcesCompat.getDrawable(resources, id, context.theme)!!.mutate()
            glyph.setTint(currentTextColor)
            foreground = glyph
            foregroundGravity = Gravity.CENTER
        }
    }

    private fun clear() {
        stopRepeating()
        bar.removeAllViews()
        panel.removeAllViews()
        selection = null
        timer = null
        preview = null
    }

    fun reset() {
        clear()
        shift = false
        caps = false
        symbols = false
    }

    fun keyboard(allowed: Boolean, selected: Boolean) {
        clear()
        language = UiStrings.language(prefs.getString("interfaceLanguage", "system"),
            LocaleList.getDefault().toLanguageTags().split(","))
        if (allowed) {
            bar.key(tr("Диктовка"), 1.1f, accent, 14, R.drawable.ime_mic) { ime.begin(Mode.VOICE) }
            selection = bar.key(tr("Выделение"), 1f, secondary, 13) { ime.begin(Mode.SELECTION) }
            showSelection(selected)
            bar.key(tr("Перевести всё"), 1.34f, secondary, 14) { ime.begin(Mode.ALL) }
        } else {
            bar.note(tr("В этом поле доступны только обычные клавиши."))
        }
        keys()
    }

    fun showSelection(selected: Boolean) {
        selection?.visibility = if (selected) VISIBLE else GONE
    }

    private fun type(value: String) {
        ime.type(value)
        if (shift && !caps && !symbols) { shift = false; keys() }
    }

    private fun keys() {
        stopRepeating()
        panel.removeAllViews()
        val rows = when {
            symbols -> listOf("1234567890", "@#₽%&-+()/", "*:;!?«»'=")
            russian -> listOf("йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю")
            else -> listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
        }
        fun row() = LinearLayout(ime).also { panel.addView(it, LayoutParams(-1, 0, 1f)) }
        for ((index, letters) in rows.withIndex()) {
            val row = row()
            if (index == 1 && !symbols) {
                val inset = resources.displayMetrics.widthPixels / (rows[0].length * 2)
                row.setPadding(inset, 0, inset, 0)
            }
            if (index == 2 && !symbols) {
                row.icon(R.drawable.ime_shift, "Регистр", 1.45f, if (shift) accent else secondary) {
                    shift = !shift
                    caps = false
                    keys()
                }.setOnLongClickListener { shift = true; caps = true; keys(); true }
            }
            for (char in letters) {
                val label = if (shift) char.uppercaseChar().toString() else char.toString()
                val key = row.key(label) { type(label) }
                if (char == 'е') key.setOnLongClickListener { type(if (shift) "Ё" else "ё"); true }
            }
            if (index == 2) {
                row.icon(R.drawable.ime_backspace, "Стереть", 1.45f) { ime.erase() }.apply {
                    setOnLongClickListener {
                        repeating = it
                        repeatErase.run()
                        true
                    }
                }
            }
        }
        val bottom = row()
        bottom.key(if (!symbols) "?123" else if (russian) "АБВ" else "ABC", 1.55f, secondary, 14) {
            symbols = !symbols
            shift = false
            caps = false
            keys()
        }
        bottom.icon(R.drawable.ime_globe, "Предыдущая клавиатура", 1.1f) { ime.previous() }
            .setOnLongClickListener { ime.picker(); true }
        bottom.key(",") { type(",") }
        val languageName = if (russian) "Русский" else "English"
        val space = bottom.key("‹     $languageName     ›", 4.7f, regular, 14,
            description = tr("Пробел") + " · " + languageName) { type(" ") }
        installSpaceGesture(space)
        bottom.key(".") { type(".") }
        bottom.icon(R.drawable.ime_enter, "Новая строка", 1.55f) { ime.newline() }
    }

    private val repeatErase = object : Runnable {
        override fun run() {
            if (repeating?.isPressed != true || !isAttachedToWindow) return stopRepeating()
            ime.erase()
            postDelayed(this, 72)
        }
    }

    private fun stopRepeating() {
        repeating = null
        removeCallbacks(repeatErase)
    }

    private fun switchLayout() {
        russian = !russian
        prefs.edit { putBoolean("ime.russian", russian) }
        shift = false
        caps = false
        symbols = false
        keys()
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun installSpaceGesture(space: View) {
        val slop = ViewConfiguration.get(ime).scaledTouchSlop.toFloat()
        var x = 0f
        var y = 0f
        var gesture: SpaceGesture? = null
        space.setOnLongClickListener { switchLayout(); true }
        ViewCompat.replaceAccessibilityAction(space, AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_LONG_CLICK,
            tr("Сменить раскладку")) { _, _ -> switchLayout(); true }
        space.setOnTouchListener { view, event ->
            val dx = event.rawX - x
            val dy = event.rawY - y
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    x = event.rawX
                    y = event.rawY
                    view.isPressed = true
                    gesture = SpaceGesture(slop, maxOf(3 * slop, dp(36).toFloat()))
                }
                MotionEvent.ACTION_MOVE -> gesture?.move(dx, dy)
                MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_CANCEL -> {
                    gesture?.cancel()
                    view.isPressed = false
                }
                MotionEvent.ACTION_UP -> {
                    view.isPressed = false
                    when (gesture?.finish(dx, dy)) {
                        SpaceGesture.Result.SWITCH -> switchLayout()
                        // Match the posted click of neighbouring letter keys during fast typing.
                        SpaceGesture.Result.SPACE -> view.post { if (view.isAttachedToWindow) view.performClick() }
                        else -> Unit
                    }
                    gesture = null
                }
            }
            true
        }
    }

    private fun LinearLayout.note(title: String, weight: Float = 2f) = TextView(ime).also {
        it.text = title
        it.gravity = Gravity.CENTER
        it.setTextColor(dim)
        it.textSize = 14f
        it.setPadding(dp(6), 0, dp(6), 0)
        addView(it, LayoutParams(0, -1, weight))
    }

    private fun cancelKey() {
        bar.key(tr("Отмена"), 1f, secondary, 14) { ime.cancelAction() }
    }

    fun listening() {
        clear()
        timer = bar.note(tr("Слушаю…"), 1.65f)
        bar.key(tr("Стоп"), 1.1f, accent, 15, R.drawable.ime_stop) { ime.stopVoice() }
        cancelKey()
        preview = panel.note("…").apply {
            layoutParams = LayoutParams(-1, -1)
            textSize = 20f
            maxLines = if (landscape) 4 else 6
            ellipsize = TextUtils.TruncateAt.END
            setTextColor(white)
        }
    }

    fun progress(seconds: Int, partial: String?) {
        timer?.text = tr("Слушаю…") + "  0:" + seconds.toString().padStart(2, '0')
        if (!partial.isNullOrBlank()) preview?.text = partial
    }

    fun recognizing() {
        bar.removeAllViews()
        bar.note(tr("Распознаю…"))
        cancelKey()
    }

    fun results(original: String? = null, translation: String? = null, target: String = "",
                error: String? = null) {
        clear()
        bar.note(tr(if (original != null) "Вставить" else "Заменить"))
        cancelKey()
        if (original != null) card("RU", original, false)
        if (translation != null) card(target.uppercase(), translation, true)
        else {
            panel.note(tr(error ?: "Перевожу…")).apply {
                layoutParams = LayoutParams(-1, 0, 1f)
                accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
            }
        }
    }

    /** Long messages scroll inside the card. Only a tap commits the whole result. */
    private fun card(code: String, value: String, translated: Boolean) {
        val scroll = ScrollView(ime).apply { isFillViewport = true }
        val text = TextView(ime).apply {
            this.text = "$code    $value"
            textSize = 17f
            setTextColor(if (translated) accent else white)
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(15), dp(10), dp(15), dp(10))
            background = backgroundFor(secondary)
            setOnClickListener { ime.applyResult(value) }
        }
        scroll.addView(text)
        panel.addView(scroll, LayoutParams(-1, 0, 1f).apply { setMargins(dp(3), dp(3), dp(3), dp(3)) })
    }

    fun problem(reason: String) {
        clear()
        bar.note("Kat")
        cancelKey()
        panel.note(tr(reason)).apply {
            layoutParams = LayoutParams(-1, -1)
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        }
    }
}
