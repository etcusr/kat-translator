package org.openoffline.translator.android

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.ViewModelProvider
import org.openoffline.translator.android.updates.UpdateController

// Text shares use only provided text, never stream URIs or the clipboard.
internal fun Intent.incomingText(): String? {
    if (type != "text/plain") return null
    val key = when (action) {
        Intent.ACTION_PROCESS_TEXT -> Intent.EXTRA_PROCESS_TEXT
        Intent.ACTION_SEND -> Intent.EXTRA_TEXT
        else -> return null
    }
    return getCharSequenceExtra(key)?.toString()?.takeUnless { it.isBlank() }
}

/** Never return a result to a normal share, or assume an unspecified selection is editable. */
internal fun Intent.editableSelection(): Boolean =
    action == Intent.ACTION_PROCESS_TEXT && type == "text/plain" &&
        !getBooleanExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)

/** Separate Android settings entry, so Back returns to the editor that opened the IME. */
class KatKeyboardSettingsActivity : MainActivity()

open class MainActivity : ComponentActivity() {
    private lateinit var translator: TranslatorState

    private companion object {
        const val TEXT_TAB = "kat.text.tab"
        const val TEXT_ENTRY = "kat.text.entry"
        const val REVIEW_AMOUNTS = "kat.text.review"
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = runCatching { intent.incomingText() }.getOrNull()
        val external = intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_PROCESS_TEXT
        val imageEntry = intent.action == Intent.ACTION_SEND && intent.type?.startsWith("image/")==true
        val imageUri = if(imageEntry && savedInstanceState==null)
            intent.incomingImageUri()?.takeIf { canReadIncomingImage(it) } else null
        if (external && text == null && !imageEntry || imageEntry && savedInstanceState == null && imageUri == null) {
            if(imageEntry) imageNotAvailable()
            finish()
            return
        }
        enableEdgeToEdge(SystemBarStyle.dark(android.graphics.Color.BLACK), SystemBarStyle.dark(android.graphics.Color.BLACK))
        translator = ViewModelProvider(this)[TranslatorState::class.java]
        // A retained ViewModel already owns live edits. Never replay the launch intent on return.
        if (imageEntry) {
            if(savedInstanceState==null && imageUri!=null) translator.openSharedImage(imageUri)
            else if(!translator.sharedPhotoEntry) {
                // A destroyed process no longer owns the preview; never replay an old share.
                imageNotAvailable(); finish(); return
            }
        } else if (savedInstanceState == null && text != null) {
            translator.mode = "text"
            translator.input = text
        } else if (savedInstanceState?.getBoolean(TEXT_TAB) == true && translator.mode != "text") {
            translator.mode = "text"
            translator.restoreTextEntry(
                savedInstanceState.getString(TEXT_ENTRY),
                savedInstanceState.getBoolean(REVIEW_AMOUNTS)
            )
        }
        val selected = if (callingActivity != null && intent.editableSelection()) text else null
        setContent { KatApp(translator, openedWithText = text != null || imageEntry,
            keyboardEntry = this is KatKeyboardSettingsActivity, onSharedClose = { finish() },
            editableSelection = selected, replaceSelection = {
                // Recheck the draft on click, including an edit just before recomposition.
                selected?.let(translator::replacementFor)?.let { replacement ->
                    setResult(RESULT_OK, Intent().putExtra(Intent.EXTRA_PROCESS_TEXT, replacement))
                    finish()
                }
            }) { busy ->
            if (busy) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } }
    }
    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (::translator.isInitialized && translator.mode == "text") {
            outState.putBoolean(TEXT_TAB, true)
            translator.currentTextEntryId()?.let { id ->
                outState.putString(TEXT_ENTRY, id)
                outState.putBoolean(REVIEW_AMOUNTS, translator.checkAmounts)
            }
        }
    }

    private fun imageNotAvailable() {
        val language=getSharedPreferences("kat",0).getString("interfaceLanguage","en") ?: "en"
        android.widget.Toast.makeText(this,UiStrings.text("Не удалось открыть изображение. Выберите другое фото.",null,language),
            android.widget.Toast.LENGTH_SHORT).show()
    }

    override fun onStart() {
        super.onStart()
        if (::translator.isInitialized) translator.foreground()
    }
    override fun onResume() {
        super.onResume()
        val updates = UpdateController.get(this)
        updates.activityResumed(this)
        if (intent.action == Intent.ACTION_MAIN) updates.foreground()
    }
    override fun onPause() {
        UpdateController.get(this).activityPaused(this)
        super.onPause()
    }
    override fun onTrimMemory(level:Int) {
        super.onTrimMemory(level)
        if(level>=android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW && ::translator.isInitialized)translator.trimMemory(releaseTranslation=level>=android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL)
    }
    override fun onLowMemory() { super.onLowMemory();if(::translator.isInitialized)translator.trimMemory(releaseTranslation=true) }
    override fun onStop() {
        if (::translator.isInitialized && !isChangingConfigurations) translator.background()
        super.onStop()
    }
}
