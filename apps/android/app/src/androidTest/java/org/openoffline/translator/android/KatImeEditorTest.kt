package org.openoffline.translator.android

import android.text.InputType
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedText
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.widget.EditText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.KatImeEditor.Mode

@RunWith(AndroidJUnit4::class)
class KatImeEditorTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()

    private fun onMain(block: () -> Unit) {
        var result: Result<Unit>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        requireNotNull(result).getOrThrow()
    }

    private fun field(value: String, start: Int = value.length, end: Int = start) =
        EditText(instrumentation.targetContext).apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            setText(value)
            setSelection(start, end)
        }

    private fun EditText.link() = requireNotNull(onCreateInputConnection(EditorInfo()))

    @Test
    fun voiceInsertsAtCursorOnceAndCanReplaceSelection() = onMain {
        val chat = field("до  после", 3)
        val connection = chat.link()
        val voice = requireNotNull(KatImeEditor.capture(connection, Mode.VOICE))
        assertEquals("", voice.text)
        assertTrue(voice.commit(connection, "слова"))
        assertFalse(voice.commit(connection, "ещё"))
        assertEquals("до слова после", chat.text.toString())
        chat.setSelection(3, 8)
        val again = requireNotNull(KatImeEditor.capture(connection, Mode.VOICE))
        assertTrue(again.commit(connection, "текста"))
        assertEquals("до текста после", chat.text.toString())

        val empty = field("")
        val link = empty.link()
        assertTrue(requireNotNull(KatImeEditor.capture(link, Mode.VOICE)).commit(link, "Привет!"))
        assertEquals("Привет!", empty.text.toString())
    }

    @Test
    fun selectionPreservesSurroundingTextAndOffsets() = onMain {
        val prefix = "A".repeat(50) + "\uD83C\uDF0D "
        val original = prefix + "Привет!"
        val chat = field(original, prefix.length + 6, prefix.length)
        val connection = chat.link()
        val selection = requireNotNull(KatImeEditor.capture(connection, Mode.SELECTION))
        assertEquals("Привет", selection.text)
        assertEquals(original, chat.text.toString())
        assertTrue(selection.commit(connection, "Hello"))
        assertEquals(prefix + "Hello!", chat.text.toString())
    }

    @Test
    fun translateAllIncludesBothSidesAndReplacesOnlyOnSuccess() = onMain {
        val original = "Доброе утро!\nКак дела?"
        val chat = field(original, 4, 8)
        val connection = chat.link()
        val draft = requireNotNull(KatImeEditor.capture(connection, Mode.ALL))
        assertEquals(original, draft.text)
        assertEquals(original, chat.text.toString())
        assertFalse(draft.commit(connection, "  "))
        assertEquals(original, chat.text.toString())
        val another = requireNotNull(KatImeEditor.capture(connection, Mode.ALL))
        assertTrue(another.commit(connection, "Morning!\nHow are you?"))
        assertEquals("Morning!\nHow are you?", chat.text.toString())
    }

    @Test
    fun refusesOtherEditorsMovedCursorAndChangedDraft() = onMain {
        val first = field("hello", 2)
        val second = field("hello", 2)
        val connection = first.link()
        val voice = requireNotNull(KatImeEditor.capture(connection, Mode.VOICE))
        assertFalse(voice.commit(second.link(), "X"))
        assertEquals("hello", second.text.toString())
        val moved = requireNotNull(KatImeEditor.capture(connection, Mode.VOICE))
        first.setSelection(1)
        assertFalse(moved.commit(connection, "X"))
        assertEquals("hello", first.text.toString())

        first.setSelection(0, 4)
        val selection = requireNotNull(KatImeEditor.capture(connection, Mode.SELECTION))
        first.text.replace(0, 1, "H")
        first.setSelection(0, 4)
        assertFalse(selection.commit(connection, "X"))
        assertEquals("Hello", first.text.toString())

        val long = field("a".repeat(100), 0)
        val link = long.link()
        val all = requireNotNull(KatImeEditor.capture(link, Mode.ALL))
        long.text.replace(99, 100, "b")
        assertFalse(all.commit(link, "X"))
        assertEquals("a".repeat(99) + "b", long.text.toString())
    }

    @Test
    fun previewRespectsPunctuationOutsideSelection() = onMain {
        val draft = field("Привет, как дела?", 8, 16)
        val link = draft.link()
        val editor = requireNotNull(KatImeEditor.capture(link, Mode.SELECTION))
        val preview = editor.forPreview("How are you?")
        assertEquals("How are you", preview)
        assertTrue(editor.commit(link, preview))
        assertEquals("Привет, How are you?", draft.text.toString())
        val full = requireNotNull(KatImeEditor.capture(link, Mode.ALL))
        assertEquals("How are you?", full.forPreview("How are you?"))
    }

    @Test
    fun aGeneratedPeriodDoesNotCollideWithAnExistingCommaOrQuestion() = onMain {
        for (next in listOf(",", "?", "。", "؟")) {
            val chat = field("Привет$next мир", 0, 6)
            val link = chat.link()
            val editor = requireNotNull(KatImeEditor.capture(link, Mode.SELECTION))
            assertEquals("Hello...", editor.forPreview("Hello..."))
            val preview = editor.forPreview("Hello.")
            assertEquals("Hello", preview)
            assertTrue(editor.commit(link, preview))
            assertEquals("Hello$next мир", chat.text.toString())
        }
    }

    @Test
    fun refusesDraftThatGrewWhileTheEditorWasPreparingTheSelection() = onMain {
        val chat = field("draft", 2)
        val editor = object : InputConnectionWrapper(chat.link(), false) {
            override fun setSelection(start: Int, end: Int): Boolean {
                chat.append(" changed")
                return super.setSelection(start, end)
            }
        }
        val all = requireNotNull(KatImeEditor.capture(editor, Mode.ALL))
        assertFalse(all.commit(editor, "X"))
        assertEquals("draft changed", chat.text.toString())
    }

    @Test
    fun rejectsMissingOversizeAndMalformedTargets() = onMain {
        assertNull(KatImeEditor.capture(null, Mode.VOICE))
        assertNull(KatImeEditor.capture(field("draft").link(), Mode.SELECTION))
        assertNull(KatImeEditor.capture(field(" \n").link(), Mode.ALL))
        assertNull(KatImeEditor.capture(field("x".repeat(4097)).link(), Mode.ALL))
        assertNull(KatImeEditor.capture(field("\uD83C\uDF0D", 1).link(), Mode.VOICE))
        val chat = field("draft")
        val connection = chat.link()
        val operation = requireNotNull(KatImeEditor.capture(connection, Mode.ALL))
        assertFalse(operation.commit(connection, "bad\u0000text"))
        assertEquals("draft", chat.text.toString())
    }

    @Test
    fun translateAllRejectsMissingPartialOrTruncatedText() = onMain {
        val chat = field("prefix tail", 0)
        val editor = object : InputConnectionWrapper(chat.link(), false) {
            var result: ExtractedText? = null
            override fun getExtractedText(request: ExtractedTextRequest, flags: Int): ExtractedText? = result
        }
        assertNull(KatImeEditor.capture(editor, Mode.ALL))
        val draft = ExtractedText().apply {
            text = "prefix"
            partialStartOffset = -1
        }
        editor.result = draft
        assertNull(KatImeEditor.capture(editor, Mode.ALL))
        draft.text = "prefix tail"
        draft.partialStartOffset = 0
        assertNull(KatImeEditor.capture(editor, Mode.ALL))
        draft.partialStartOffset = -1
        draft.startOffset = 1
        assertNull(KatImeEditor.capture(editor, Mode.ALL))
        assertEquals("prefix tail", chat.text.toString())
    }

    @Test
    fun ignoresNoOpSelectionAndDisconnectedEditor() = onMain {
        val chat = field("unchanged", 2)
        val editor = object : InputConnectionWrapper(chat.link(), false) {
            var disconnected = false
            override fun setSelection(start: Int, end: Int) = true
            override fun getExtractedText(request: ExtractedTextRequest, flags: Int): ExtractedText? {
                check(!disconnected)
                return super.getExtractedText(request, flags)
            }
        }
        val selectionIgnored = requireNotNull(KatImeEditor.capture(editor, Mode.ALL))
        assertFalse(selectionIgnored.commit(editor, "X"))
        val disconnected = requireNotNull(KatImeEditor.capture(editor, Mode.ALL))
        editor.disconnected = true
        assertFalse(disconnected.commit(editor, "Y"))
        assertNull(KatImeEditor.capture(editor, Mode.ALL))
        assertEquals("unchanged", chat.text.toString())
    }

    @Test
    fun blocksSensitiveEditorsBeforeProcessing() {
        assertFalse(KatImeEditor.supports(null))
        val info = EditorInfo().apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        }
        assertTrue(KatImeEditor.supports(info))
        info.imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        assertFalse(KatImeEditor.supports(info))
        info.imeOptions = 0
        for (type in listOf(
            InputType.TYPE_NULL,
            InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD
        )) {
            info.inputType = type
            assertFalse(KatImeEditor.supports(info))
        }
    }
}
