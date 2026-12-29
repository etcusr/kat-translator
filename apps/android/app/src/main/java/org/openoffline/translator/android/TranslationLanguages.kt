package org.openoffline.translator.android

import org.openoffline.translator.android.packages.PackageCatalog
import org.openoffline.translator.inference.IndexLanguage
import org.openoffline.translator.inference.IndexLanguages

/** ChatGPT receives a language code, with no Index prompt or downloaded weights. */
internal object TranslationLanguages {
    val online = IndexLanguages.all + IndexLanguage("ban", "Балийский", "Balinese", "", "🇮🇩")
    val byId = online.associateBy { it.id }
    fun canUseOffline(from: String, to: String, pair: DialogPair? = null): Boolean {
        if (pair != null) return pair.first in IndexLanguages.byId && pair.second in IndexLanguages.byId
        return to in IndexLanguages.byId && (from == "auto" || from in IndexLanguages.byId)
    }
    fun coversVox(from: String, to: String): Boolean =
        from in PackageCatalog.voxLanguages && to in PackageCatalog.voxLanguages

    fun canPrepareVox(from: String, to: String): Boolean =
        if (from == "auto") to in PackageCatalog.voxLanguages else coversVox(from, to)

    /** The same pair is routed identically on every device. A manual Index choice stays pinned. */
    fun resolveOffline(from: String, to: String, choice: String, installed: (String) -> Boolean): String? {
        if (!canUseOffline(from, to)) return null
        if (choice == "index") return "index".takeIf { installed(it) }
        if (coversVox(from, to) && installed("vox")) return "vox"
        return "index".takeIf { installed(it) }
    }
    // The Translate button and idle warmup run before we know the source.
    // The real request must resolve again with the detected language.
    fun initialModel(from: String, to: String, choice: String, installed: (String) -> Boolean): String? {
        if (from == "auto" && choice != "index" && canPrepareVox(from, to) && installed("vox")) return "vox"
        return resolveOffline(from, to, choice, installed)
    }
    fun choices(onlineEnabled: Boolean) = if (onlineEnabled) online else IndexLanguages.all
}

/** Mobile quality selection becomes visible only after a complete suitable device probe.
 * A missing model disables the switch, never starts a download. */
internal data class TranslationQualitySwitch(
    val visible:Boolean,val checked:Boolean,val enabled:Boolean
) {
    companion object {
        fun resolve(probePassed:Boolean,indexSelected:Boolean,indexReady:Boolean,
                    compactReady:Boolean,online:Boolean,busy:Boolean)=TranslationQualitySwitch(
            probePassed,indexSelected,probePassed && indexReady && compactReady && !online && !busy)
    }
}
