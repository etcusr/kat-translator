package org.openoffline.translator.android

import org.openoffline.translator.android.packages.PackageCatalog
import java.io.File

/** A model an error names; the notice downloads it instead of only pointing to Models. */
data class MissingPackage(val message:String,val ids:List<String>,val workspace:String)
internal class MissingPackageException(message:String,val ids:List<String>):IllegalStateException(message)

internal fun requirePackagePath(id:String,path:File?,message:()->String):File =
    path ?: throw MissingPackageException(message(),listOf(id))

internal fun translationPackageFor(model:String):String? = when(model) {
    "vox" -> PackageCatalog.VOX_ID
    else -> PackageCatalog.INDEX_MODELS[model]?.second
}

/** Open OCR needs a text detector; the fast mobile detector is the one Models recommends. */
internal const val OCR_DETECTOR_DOWNLOAD="ppocr-v5-mobile-det"

/** A retired or unknown manual choice must never start a replacement download. */
internal fun supportedTranslation(value: String?): String =
    when (value) {
        "index", "vox" -> value
        else -> AUTO_TRANSLATION
    }
