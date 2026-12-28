package org.openoffline.translator.android

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.os.SystemClock
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.LinearLayout
import android.widget.LinearLayout.LayoutParams
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import kotlin.math.abs
import kotlin.math.min

/** The visible gutters are inside the hit area, including at the edges of a row. */
internal class KatImeKeys(private val ui: KatKeyboardView) {
    private val ime get() = ui.ime
    private val prefs get() = ui.prefs
    private var layout = KatLayouts.current(prefs)
    private var symbols = false
    private var shift = false
    private var caps = false
    private var lastShift = 0L
    private var repeating: View? = null
    private var variants = false
    private var spaceHold: Runnable? = null
    private lateinit var panel: LinearLayout

    fun reset() {
        stopRepeating()
        cancelHold()
        shift = false
        caps = false
        symbols = false
        variants = false
        lastShift = 0
    }

    fun show(container: LinearLayout) {
        panel = container
        layout = KatLayouts.current(prefs)
        drawRows()
    }

    private fun dismissVariants() {
        if (variants) {
            ui.toolbar()
            variants = false
        }
    }

    private fun type(value: String) {
        dismissVariants()
        ime.type(value)
        lastShift = 0
        if (shift && !caps && !symbols) {
            shift = false
            drawRows()
        }
    }

    private fun row(): LinearLayout = LinearLayout(ime).also {
        panel.addView(it, LayoutParams(-1, ui.dp(ui.rowHeight)))
    }

    private fun LinearLayout.key(button: TextView, weight: Float, color: Int, radius: Int = 8,
                                 action: () -> Unit): TextView {
        button.background = ui.surface(color, radius, 2, if (ui.landscape) 2 else 4)
        button.setPadding(0, 0, 0, 0)
        ui.bind(button) { dismissVariants(); action() }
        addView(button, LayoutParams(0, -1, weight))
        return button
    }

    private fun LinearLayout.icon(res: Int, label: String, weight: Float, fill: Int = ui.secondary,
                                  radius: Int = 16, action: () -> Unit): TextView {
        val button = TextView(ime).apply {
            foreground = ui.glyph(res, if (fill == ui.accent) ui.ink else ui.white)
            foregroundGravity = Gravity.CENTER
            contentDescription = ui.tr(label)
        }
        return key(button, weight, fill, radius, action)
    }

    private fun LinearLayout.letter(ch: Char, digit: Char? = null) {
        val title = layout.label(ch, shift)
        val options = layout.alternatives(ch).map { layout.label(it, shift) } + listOfNotNull(digit?.toString())
        val label = Letter(ime, title, digit?.toString().orEmpty(), ui.landscape)
        label.setTextColor(ui.white)
        val button = key(label, 1f, ui.regular) { type(title) }
        if (options.isNotEmpty()) button.setOnLongClickListener {
            if (options.size == 1) type(options.first())
            else {
                variants = true
                ui.variants(options) { value -> variants = false; type(value) }
            }
            true
        }
    }

    private fun drawRows() {
        stopRepeating()
        cancelHold()
        dismissVariants()
        panel.removeAllViews()
        val numbers = "1234567890"
        val rows = if (symbols) listOf(numbers, "@#₽%&-+()/", "*:;!?«»'=") else layout.rows
        for ((index, letters) in rows.withIndex()) {
            val row = row()
            val gutter = if (index == 1 && !symbols) ((rows[0].length - letters.length) / 2f).coerceIn(0f, .5f) else 0f
            if (gutter > 0) row.addView(View(ime), LayoutParams(0, 1, gutter))
            val side = ((rows[0].length - letters.length) / 2f).coerceIn(1.35f, 1.8f)
            if (index == 2 && !symbols) {
                val color = when { caps -> ui.accent; shift -> 0xff515b41.toInt(); else -> ui.secondary }
                val button = row.icon(R.drawable.ime_shift, "Регистр", side, color) {
                    val now = SystemClock.uptimeMillis()
                    caps = shift && !caps && now - lastShift < ViewConfiguration.getDoubleTapTimeout()
                    shift = caps || !shift
                    lastShift = now
                    drawRows()
                }
                button.isSelected = shift
                button.setOnLongClickListener { shift = true; caps = true; drawRows(); true }
            }
            for ((position, ch) in letters.withIndex()) {
                row.letter(ch, if (index == 0 && !symbols) numbers.getOrNull(position) else null)
            }
            if (gutter > 0) row.addView(View(ime), LayoutParams(0, 1, gutter))
            if (index == 2) {
                row.icon(R.drawable.ime_backspace, "Стереть", side) { ime.erase() }.setOnLongClickListener {
                    repeating = it
                    repeatErase.run()
                    true
                }
            }
        }

        val bottom = row()
        val letters = if (layout.code == "ru" || layout.code == "uk") "АБВ" else "ABC"
        bottom.key(ui.buttonLabel(if (symbols) letters else "?123", 18), 1.65f, ui.secondary, 22) {
            symbols = !symbols
            shift = false
            caps = false
            drawRows()
        }
        bottom.letter(',')
        bottom.icon(R.drawable.ime_globe, "Предыдущая клавиатура", 1.15f, ui.secondary, 24) { ime.previous() }
            .setOnLongClickListener { ime.picker(); true }
        val name = if (KatLayouts.enabled(prefs).size == 1) layout.name else "‹    " + layout.name + "    ›"
        val space = bottom.key(ui.buttonLabel(name, 16, ui.white), 4.65f, ui.regular, 10) { type(" ") }
        space.contentDescription = ui.tr("Пробел") + " · " + layout.name
        installSpaceGesture(space)
        bottom.letter('.')
        bottom.icon(R.drawable.ime_enter, "Новая строка", 1.55f, ui.accent, 28) { ime.newline() }
    }

    private val repeatErase = object : Runnable {
        override fun run() {
            if (repeating?.isPressed != true || !ui.isAttachedToWindow) return stopRepeating()
            ime.erase()
            ui.postDelayed(this, 72)
        }
    }

    private fun stopRepeating() {
        repeating = null
        ui.removeCallbacks(repeatErase)
    }

    private fun cancelHold() {
        spaceHold?.let { ui.removeCallbacks(it) }
        spaceHold = null
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun installSpaceGesture(space: View) {
        val slop = ViewConfiguration.get(ime).scaledTouchSlop.toFloat()
        var x = 0f
        var y = 0f
        var gesture: SpaceGesture? = null
        space.setOnLongClickListener { ui.showLanguages(); true }
        ViewCompat.replaceAccessibilityAction(space, AccessibilityNodeInfoCompat.AccessibilityActionCompat.ACTION_LONG_CLICK,
            ui.tr("Выбрать раскладку")) { view, _ -> view.performLongClick() }
        space.setOnTouchListener { view, event ->
            val dx = event.rawX - x
            val dy = event.rawY - y
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    x = event.rawX
                    y = event.rawY
                    view.isPressed = true
                    gesture = SpaceGesture(slop, maxOf(3 * slop, ui.dp(36).toFloat()))
                    cancelHold()
                    val hold = Runnable {
                        if (view.isAttachedToWindow && view.isPressed) {
                            gesture?.cancel()
                            view.isPressed = false
                            view.performLongClick()
                        }
                    }
                    spaceHold = hold
                    ui.postDelayed(hold, ViewConfiguration.getLongPressTimeout().toLong())
                }
                MotionEvent.ACTION_MOVE -> {
                    if (abs(dx) > slop || abs(dy) > slop) cancelHold()
                    gesture?.move(dx, dy)
                }
                MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_CANCEL -> {
                    cancelHold()
                    gesture?.cancel()
                    view.isPressed = false
                }
                MotionEvent.ACTION_UP -> {
                    cancelHold()
                    view.isPressed = false
                    when (gesture?.finish(dx, dy)) {
                        SpaceGesture.Result.SWITCH -> {
                            val next = KatLayouts.switch(prefs, if (dx > 0) 1 else -1)
                            if (next != layout) {
                                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                                reset()
                                layout = next
                                ui.toolbar()
                                drawRows()
                            }
                        }
                        SpaceGesture.Result.SPACE -> view.post { if (view.isAttachedToWindow) view.performClick() }
                        else -> Unit
                    }
                    gesture = null
                }
            }
            true
        }
    }

    /** Keep labels at their intended height. Only wide letters on narrow phones need fitting. */
    @SuppressLint("AppCompatCustomView")
    private class Letter(context: Context, label: String, private val digit: String, landscape: Boolean) : TextView(context) {
        private val density = resources.displayMetrics.density
        private val hintPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xffc2c5ca.toInt()
            textSize = (if (landscape) 9 else 10) * density
            textAlign = Paint.Align.RIGHT
        }
        init {
            text = label
            gravity = Gravity.CENTER
            includeFontPadding = false
            maxLines = 1
            setTextSize(TypedValue.COMPLEX_UNIT_DIP, if (landscape) 23f else 27f)
            typeface = Typeface.create("sans-serif", Typeface.NORMAL)
        }

        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            super.onSizeChanged(w, h, oldw, oldh)
            val naturalWidth = paint.measureText(text.toString()) / textScaleX
            if (naturalWidth > 0f && w > 0) textScaleX = min(1f, (w - 5 * density).coerceAtLeast(1f) / naturalWidth)
        }

        override fun onDraw(canvas: Canvas) {
            if (digit.isNotEmpty()) {
                canvas.drawText(digit, width - 5 * density, 4 * density + hintPaint.textSize, hintPaint)
                canvas.save()
                canvas.translate(0f, 3 * density)
            }
            super.onDraw(canvas)
            if (digit.isNotEmpty()) canvas.restore()
        }
    }
}
