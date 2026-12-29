package org.openoffline.translator.android

import android.os.Build
import android.text.InputType
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputConnection

/**
 * One user-initiated operation. Capture and commit on the IME thread, discarding
 * this object when the input session changes. No intermediate text is written.
 */
internal class KatImeEditor private constructor(
    private val source: InputConnection,
    private val mode: Mode,
    private val initial: Snapshot
) {
    enum class Mode { VOICE, SELECTION, ALL }

    private data class Snapshot(val offset: Int, val start: Int, val end: Int, val content: String) {
        val left get() = minOf(start, end)
        val right get() = maxOf(start, end)
    }

    val text: String = when (mode) {
        Mode.VOICE -> ""
        Mode.SELECTION -> initial.content.substring(initial.left, initial.right)
        Mode.ALL -> initial.content
    }

    /** A translator may supply punctuation that already follows the selected words. */
    fun forPreview(value: String): String {
        if (mode != Mode.SELECTION) return value
        val next = initial.content.getOrNull(initial.right) ?: return value
        val marks = ".?!,;:…。！？、，؛،؟۔।"
        val last = value.lastOrNull() ?: return value
        val redundant = next == last || last in ".。" && text.last() !in marks
        return if (next in marks && redundant && !text.endsWith(last) && !value.endsWith("...") &&
            value.dropLast(1).isNotBlank()) value.dropLast(1) else value
    }

    private var consumed = false

    /** True means the editor accepted the command. Do not retry a rejected write. */
    fun commit(connection: InputConnection?, replacement: String): Boolean {
        if (consumed) return false
        consumed = true
        if (connection !== source || replacement.isBlank() || '\u0000' in replacement) return false
        return try {
            if (read(source, mode) != initial) return false
            val start = if (mode == Mode.ALL) 0 else initial.offset + initial.left
            val end = if (mode == Mode.ALL) initial.content.length else initial.offset + initial.right
            val changeSelection = mode == Mode.ALL && (initial.left != start || initial.right != end)
            if (Build.VERSION.SDK_INT >= 34 && !changeSelection) {
                // A single editor command finishes composition and replaces this exact range.
                source.replaceText(start, end, replacement, 1, null)
            } else {
                if (!source.finishComposingText()) return false
                if (changeSelection) {
                    // Even the default replaceText can ignore a failed setSelection.
                    // Verify the exact selection before replacing the entire draft.
                    if (!source.setSelection(start, end)) return false
                    // A field may have grown while composition was finishing. Looking at
                    // the selected substring alone would miss a newly appended suffix.
                    val selected = read(source, mode) ?: return false
                    if (selected.left != start || selected.right != end || selected.content != text) return false
                } else if (read(source, mode) != initial) {
                    // Older editors commit at the *current* cursor after composing ends.
                    return false
                }
                source.commitText(replacement, 1)
            }
        } catch (_: RuntimeException) {
            false // The remote editor may disappear during an edit.
        }
    }

    companion object {
        private const val MAX_CHARS = 4096
        private const val CONTEXT = 24

        /** Only applies to dictation and translation, not normal key presses. */
        fun supports(info: EditorInfo?): Boolean {
            val type = info?.inputType ?: return false
            if (type and InputType.TYPE_MASK_CLASS != InputType.TYPE_CLASS_TEXT) return false
            if (info.imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0) return false
            return when (type and InputType.TYPE_MASK_VARIATION) {
                InputType.TYPE_TEXT_VARIATION_PASSWORD,
                InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
                InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD -> false
                else -> true
            }
        }

        fun capture(connection: InputConnection?, mode: Mode): KatImeEditor? {
            if (connection == null) return null
            return try {
                val snapshot = read(connection, mode) ?: return null
                val editor = KatImeEditor(connection, mode, snapshot)
                if (mode != Mode.VOICE && editor.text.isBlank()) return null
                editor
            } catch (_: RuntimeException) {
                null
            }
        }

        private fun read(connection: InputConnection, mode: Mode): Snapshot? {
            if (mode != Mode.ALL) {
                // A short guard on both sides catches changed cursor context.
                val nearby = connection.getSurroundingText(CONTEXT, CONTEXT, 0)
                if (nearby != null && nearby.offset >= 0) {
                    return snapshot(nearby.text, nearby.offset, nearby.selectionStart, nearby.selectionEnd)
                }
                // Editors using the default getSurroundingText can report offset -1.
                // Require absolute positions before attempting a replacement.
            }
            val request = ExtractedTextRequest().apply { hintMaxChars = MAX_CHARS + 1 }
            val draft = connection.getExtractedText(request, 0) ?: return null
            if (draft.startOffset != 0 || draft.partialStartOffset != -1) return null
            val content = draft.text ?: return null
            if (content.length > MAX_CHARS) return null
            val full = snapshot(content, 0, draft.selectionStart, draft.selectionEnd) ?: return null
            if (mode == Mode.ALL) {
                // An editor can truncate the end despite a zero startOffset.
                // Ask for one extra unit at each edge and reject inconsistencies.
                val check = connection.getSurroundingText(
                    full.left + 1, full.content.length - full.right + 1, 0
                ) ?: return null
                if (check.offset !in -1..0 || check.text.toString() != full.content ||
                    minOf(check.selectionStart, check.selectionEnd) != full.left ||
                    maxOf(check.selectionStart, check.selectionEnd) != full.right) return null
            }
            return full
        }

        private fun snapshot(value: CharSequence, offset: Int, start: Int, end: Int): Snapshot? {
            if (value.length > MAX_CHARS + 2 * CONTEXT || offset > Int.MAX_VALUE - value.length ||
                start !in 0..value.length || end !in 0..value.length ||
                maxOf(start, end) - minOf(start, end) > MAX_CHARS) return null
            val content = value.toString()
            fun splitsPair(index: Int) = index in 1 until content.length &&
                content[index - 1].isHighSurrogate() && content[index].isLowSurrogate()
            if (splitsPair(start) || splitsPair(end) || '\u0000' in content) return null
            return Snapshot(offset, start, end, content)
        }
    }
}
