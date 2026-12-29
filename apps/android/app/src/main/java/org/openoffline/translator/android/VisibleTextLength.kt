package org.openoffline.translator.android

import java.text.BreakIterator

/** Count visible characters. Preserve platform grapheme boundaries for mixed scripts,
 * decomposed accents and emoji. Short ordinary drafts avoid an ICU iterator entirely. */
internal fun visibleTextLength(text: String, checkActive: () -> Unit = {}): Int {
    var count = 0
    var cr = false
    for (i in text.indices) {
        if (i % 1024 == 0) checkActive()
        val c = text[i]
        if (c.code > 127 && c !in 'А'..'я' && c != 'Ё' && c != 'ё') {
            val iterator = BreakIterator.getCharacterInstance()
            iterator.setText(text)
            count = 0
            while (iterator.next() != BreakIterator.DONE) {
                if (++count % 1024 == 0) checkActive()
            }
            return count
        }
        if (!cr || c != '\n') count++
        cr = c == '\r'
    }
    return count
}
