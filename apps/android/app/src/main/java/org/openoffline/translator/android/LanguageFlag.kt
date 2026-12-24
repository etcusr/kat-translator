package org.openoffline.translator.android

import android.graphics.Paint
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp

/** Keep catalog flags distinct from language names; Auto and absent glyphs have a neutral symbol. */
internal fun languageFlagSymbol(id:String) =
    TranslationLanguages.byId[id]?.flag?.takeIf { it.isNotBlank() } ?: "◎"

// Custom non-accessibility metadata for exact UI regression checks; TalkBack
// reads the localized language name on its existing clickable parent instead.
internal val LanguageFlagSymbol = SemanticsPropertyKey<String>("LanguageFlagSymbol")

@Composable internal fun LanguageFlag(
    id:String, tag:String, modifier:Modifier=Modifier, size:TextUnit=15.sp
) {
    val catalog=languageFlagSymbol(id)
    val symbol=remember(catalog) {
        if(catalog=="◎" || Paint().hasGlyph(catalog)) catalog else "◎"
    }
    Text(symbol, fontSize=size, maxLines=1, softWrap=false,
        modifier=modifier.clearAndSetSemantics {
            testTag=tag
            this[LanguageFlagSymbol]=symbol
        })
}
