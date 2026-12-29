package org.openoffline.translator.android

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.StateListDrawable
import android.os.LocaleList
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.WindowInsets
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.content.res.ResourcesCompat
import kotlin.math.roundToInt
import org.openoffline.translator.android.KatImeEditor.Mode

/** Keyboard and result pages share one palette, toolbar and touch feedback policy. */
@SuppressLint("ViewConstructor", "SetTextI18n")
internal class KatKeyboardView(val ime: KatInputMethodService) : LinearLayout(ime) {
    val prefs = ime.getSharedPreferences("kat", Context.MODE_PRIVATE)
    val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
    val rowHeight = if (landscape) 41 else 58
    private val barHeight = if (landscape) 44 else 52
    val accent = 0xffc9fa43.toInt()
    val ink = 0xff18191c.toInt()
    val white = 0xfff1f2f4.toInt()
    val dim = 0xffb7bbc3.toInt()
    val secondary = 0xff282a2e.toInt()
    val regular = 0xff36383d.toInt()
    private val keyboard = KatImeKeys(this)
    private var language = "ru"
    private val bar = LinearLayout(ime).apply { gravity = Gravity.CENTER_VERTICAL }
    private val panel = LinearLayout(ime).apply { orientation = VERTICAL }
    private var selection: View? = null
    private var timer: TextView? = null
    private var preview: TextView? = null
    private var translatedPreview: TextView? = null
    private var allowed = false
    private var selected = false

    init {
        orientation = VERTICAL
        layoutDirection = LAYOUT_DIRECTION_LTR
        setBackgroundColor(ink)
        setPadding(dp(3), dp(1), dp(3), dp(6))
        setOnApplyWindowInsetsListener { _, insets ->
            val bars = insets.getInsets(WindowInsets.Type.navigationBars() or WindowInsets.Type.displayCutout())
            setPadding(dp(3) + bars.left, dp(1), dp(3) + bars.right, dp(6) + bars.bottom)
            insets
        }
        importantForAutofill = IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        importantForContentCapture = IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS
        addView(bar, LayoutParams(-1, dp(barHeight)))
        addView(panel, LayoutParams(-1, -2))
    }

    fun tr(value: String) = UiStrings.text(value, language = language)
    fun dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()

    fun glyph(id: Int, tint: Int = white): Drawable =
        ResourcesCompat.getDrawable(resources, id, context.theme)!!.mutate().apply { setTint(tint) }

    fun shape(color: Int, radius: Int = 9): Drawable = GradientDrawable().apply {
        cornerRadius = dp(radius).toFloat()
        setColor(color)
    }

    fun surface(color: Int, radius: Int, x: Int = 0, y: Int = 0): Drawable {
        val pressed = if (color == accent) 0xffa4c947.toInt() else 0xff50545c.toInt()
        return InsetDrawable(StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_pressed), shape(pressed, radius))
            addState(intArrayOf(), shape(color, radius))
        }, dp(x), dp(y), dp(x), dp(y))
    }

    fun bind(view: View, action: () -> Unit) {
        view.isFocusable = true
        view.isHapticFeedbackEnabled = prefs.getBoolean("ime.haptics", true)
        view.setOnClickListener {
            if (it.isAttachedToWindow) {
                it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                action()
            }
        }
    }

    fun buttonLabel(title: String, size: Int, color: Int = white) = TextView(ime).apply {
        text = title
        gravity = Gravity.CENTER
        setTextColor(color)
        includeFontPadding = false
        maxLines = 1
        setAutoSizeTextTypeUniformWithConfiguration(11, size, 1, TypedValue.COMPLEX_UNIT_SP)
    }

    private fun tool(icon: Int, label: String, fill: Int = Color.TRANSPARENT, action: () -> Unit): ImageView {
        val size = if (landscape) 44 else 50
        return ImageView(ime).apply {
            setImageDrawable(glyph(icon, if (fill == accent) ink else white))
            scaleType = ImageView.ScaleType.CENTER
            contentDescription = tr(label)
            tooltipText = contentDescription
            background = surface(fill, 28, 5, 5)
            bind(this, action)
            bar.addView(this, LayoutParams(dp(size), dp(size)))
        }
    }

    private fun heading(title: String, color: Int = dim): TextView =
        buttonLabel(title, 15, color).also { bar.addView(it, LayoutParams(0, -1, 1f)) }

    private fun pill(title: String, icon: Int, action: () -> Unit) {
        val label = buttonLabel(tr(title), 15, ink).apply {
            background = surface(accent, 30, 4, 5)
            setPadding(dp(15), 0, dp(15), 0)
            typeface = Typeface.DEFAULT_BOLD
            setCompoundDrawablesWithIntrinsicBounds(glyph(icon, ink), null, null, null)
            compoundDrawablePadding = dp(6)
            bind(this, action)
        }
        bar.addView(label, LayoutParams(dp(if (title == "Стоп") 113 else 138), dp(if (landscape) 44 else 50)))
    }

    fun reset() {
        keyboard.reset()
        bar.removeAllViews()
        panel.removeAllViews()
        selection = null
        timer = null
        preview = null
        translatedPreview = null
    }

    fun keyboard(allowed: Boolean, selected: Boolean) {
        reset()
        this.allowed = allowed
        this.selected = selected
        language = UiStrings.language(prefs.getString("interfaceLanguage", "system"),
            LocaleList.getDefault().toLanguageTags().split(","))
        toolbar()
        keyboard.show(panel)
    }

    fun toolbar() {
        bar.removeAllViews()
        tool(R.drawable.ime_settings, "Настройки клавиатуры", secondary) { ime.settings() }
        if (!allowed) {
            heading(tr("В этом поле доступны только обычные клавиши."))
            return
        }
        val pair = KatImeLanguages.pair(prefs)
        val pairLabel = buttonLabel(pair.first.uppercase() + "  ↔  " + pair.second.uppercase(), 15, dim)
        pairLabel.background = surface(Color.TRANSPARENT, 20, 2, 6)
        pairLabel.contentDescription = tr("Языки клавиатуры") + " · " + pairLabel.text
        bind(pairLabel) { ime.settings() }
        bar.addView(pairLabel, LayoutParams(dp(96), -1))
        bar.addView(View(ime), LayoutParams(0, 1, 1f))
        selection = tool(R.drawable.ime_selection, "Перевести выделенное", secondary) { ime.begin(Mode.SELECTION) }
        showSelection(selected)
        tool(R.drawable.ime_translate, "Перевести всё", regular) { ime.begin(Mode.ALL) }
        tool(R.drawable.ime_mic, "Диктовка", accent) { ime.begin(Mode.VOICE) }
    }

    fun showSelection(selected: Boolean) {
        this.selected = selected
        selection?.visibility = if (selected) VISIBLE else GONE
    }

    fun variants(labels: List<String>, choose: (String) -> Unit) {
        bar.removeAllViews()
        for (value in labels) {
            val item = buttonLabel(value, 24)
            item.background = surface(regular, 9, 2, 3)
            bind(item) { toolbar(); choose(value) }
            bar.addView(item, LayoutParams(0, -1, 1f))
        }
        tool(R.drawable.ime_close, "Закрыть") { toolbar() }
    }

    fun showLanguages() {
        reset()
        tool(R.drawable.ime_close, "Закрыть") { ime.cancelAction() }
        heading(tr("Языки клавиатуры"), white)
        tool(R.drawable.ime_settings, "Настройки клавиатуры") { ime.settings() }
        val current = KatLayouts.current(prefs)
        val list = LinearLayout(ime).apply { orientation = VERTICAL }
        for (layout in KatLayouts.enabled(prefs)) {
            val checked = current == layout
            val label = buttonLabel(layout.name, 18, if (checked) accent else white)
            label.gravity = Gravity.CENTER_VERTICAL
            label.background = surface(if (checked) regular else secondary, 13, 6, 2)
            label.setPadding(dp(22), 0, dp(22), 0)
            label.isSelected = checked
            if (checked) label.setCompoundDrawablesWithIntrinsicBounds(null, null, glyph(R.drawable.ime_check, accent), null)
            bind(label) { KatLayouts.select(prefs, layout.code); ime.cancelAction() }
            list.addView(label, LayoutParams(-1, dp(52)))
        }
        panel.addView(ScrollView(ime).apply { addView(list) }, LayoutParams(-1, dp(rowHeight * 4)))
    }

    private fun cancelKey() {
        tool(R.drawable.ime_close, "Отмена", secondary) { ime.cancelAction() }
    }

    fun listening() {
        reset()
        cancelKey()
        timer = heading(tr("Слушаю…"), white)
        pill("Стоп", R.drawable.ime_stop) { ime.stopVoice() }
        val (from, to) = KatImeLanguages.direction(prefs, "", true)
        val card = resultCard()
        preview = card.resultRow(from, "…", false, false)
        card.divider()
        translatedPreview = card.resultRow(to, "…", true, false)
    }

    fun progress(seconds: Int) {
        timer?.text = tr("Слушаю…") + "  " + KatImeDictation.elapsed(seconds)
    }

    private fun updateLive(field: TextView?, value: String) {
        field ?: return
        field.text = value
        (field.parent as? ScrollView)?.let { it.post { it.fullScroll(FOCUS_DOWN) } }
    }

    fun draft(original: String, text: String) {
        updateLive(preview, if (original.isBlank()) text else "$original\n$text")
    }
    fun liveOriginal(text: String) {
        updateLive(preview, text)
        if (translatedPreview?.text == "…") updateLive(translatedPreview, tr("Перевожу…"))
    }
    fun liveTranslation(text: String?, reviewRequired: Boolean = false) =
        updateLive(translatedPreview, text ?: tr(if (reviewRequired) "Проверьте распознанный текст. Перевод приостановлен."
            else "Не удалось перевести. Проверьте модель в Kat."))

    fun recognizing() {
        bar.removeAllViews()
        cancelKey()
        timer = heading(tr("Распознаю…"), white)
    }

    fun processed(samples: Int, total: Int) {
        val percent = samples * 100L / total.coerceAtLeast(1)
        timer?.text = tr("Распознаю…") + "  " + percent + "%"
    }

    private fun resultCard() = LinearLayout(ime).apply {
        orientation = VERTICAL
        background = shape(secondary, 20)
        clipToOutline = true
        panel.addView(this, LayoutParams(-1, -2).apply { setMargins(dp(6), dp(3), dp(6), dp(4)) })
    }

    private fun LinearLayout.divider() {
        addView(View(ime).apply { setBackgroundColor(0xff42454b.toInt()) },
            LayoutParams(-1, dp(1)).apply { setMargins(dp(16), 0, dp(16), 0) })
    }

    fun results(original: String, from: String, to: String, fromVoice: Boolean,
                translation: String? = null, error: String? = null, checkAmounts: Boolean = false) {
        reset()
        cancelKey()
        heading(from.uppercase() + "   →   " + to.uppercase(), white)
        if (translation != null && !fromVoice) {
            pill("Заменить", R.drawable.ime_check) { ime.applyResult(translation) }
        } else {
            // Voice results offer two independent actions. Neither is preselected.
            bar.addView(View(ime), LayoutParams(dp(50), 1))
        }
        val card = resultCard()
        card.resultRow(from, original, false, fromVoice)
        card.divider()
        if (translation != null) {
            if (checkAmounts) card.addView(TextView(ime).apply {
                text = tr("Сверьте с оригиналом сумму, валюту, вес или время.")
                textSize = 14f
                setTextColor(0xffffd477.toInt())
                setPadding(dp(13), dp(6), dp(13), 0)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }, LayoutParams(-1, -2))
            card.resultRow(to, translation, true, true)
        } else card.status(error ?: "Перевожу…", error == null)
    }

    /** Short drafts fit two compact rows. Long drafts scroll independently inside either row. */
    private fun LinearLayout.resultRow(code: String, value: String, translated: Boolean, actionable: Boolean): TextView {
        val foregroundColor = if (translated) accent else dim
        val row = LinearLayout(ime).apply {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(if (landscape) 58 else 74)
            setPadding(dp(13), 0, dp(13), 0)
            if (actionable) {
                background = surface(if (translated) 0xff30352c.toInt() else Color.TRANSPARENT, 0)
                bind(this) { ime.applyResult(value) }
            }
        }
        val tag = buttonLabel(code.uppercase(), 13, foregroundColor).apply {
            typeface = Typeface.DEFAULT_BOLD
            background = shape(if (translated) 0xff424e32.toInt() else regular, 9)
            setPadding(dp(4), 0, dp(4), 0)
        }
        row.addView(tag, LayoutParams(dp(42), dp(30)))
        val max = dp(rowHeight * 2)
        val scroll = object : ScrollView(ime) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(max, MeasureSpec.AT_MOST))
            }
        }
        val body = TextView(ime).apply {
            text = value
            textSize = if (translated) 20f else 17f
            setTextColor(if (translated || actionable) white else 0xffc7cad0.toInt())
            setPadding(dp(12), dp(12), dp(10), dp(12))
            if (actionable) bind(this) { ime.applyResult(value) }
        }
        scroll.addView(body)
        row.addView(scroll, LayoutParams(0, -2, 1f))
        if (actionable) {
            val icon = ImageView(ime).apply {
                setImageDrawable(glyph(R.drawable.ime_insert, foregroundColor))
                importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            }
            row.addView(icon, LayoutParams(dp(24), dp(24)))
            body.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            row.contentDescription = tr(if (translated) "Перевод" else "Оригинал") + " · " + code.uppercase() + " · " + value
        }
        addView(row, LayoutParams(-1, -2))
        return body
    }

    private fun LinearLayout.status(message: String, pending: Boolean) {
        val line = LinearLayout(ime).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(14), dp(18), dp(14))
            minimumHeight = dp(if (landscape) 58 else 74)
        }
        if (pending) {
            line.addView(ProgressBar(ime).apply {
                indeterminateTintList = android.content.res.ColorStateList.valueOf(accent)
            }, LayoutParams(dp(24), dp(24)).apply { marginEnd = dp(15) })
        }
        line.addView(TextView(ime).apply {
            setTextColor(if (pending) dim else white)
            textSize = 16f
            text = tr(message)
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        }, LayoutParams(0, -2, 1f))
        addView(line, LayoutParams(-1, -2))
    }

    fun problem(reason: String) {
        reset()
        cancelKey()
        heading("Kat", white)
        tool(R.drawable.ime_settings, "Настройки клавиатуры", secondary) { ime.settings() }
        panel.status(reason, false)
    }
}
