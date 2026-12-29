package org.openoffline.translator.android

/** Serialized worker ownership: release the inactive native context before acquiring another. */
internal class TranslationResources<I : AutoCloseable, O : AutoCloseable> : AutoCloseable {
    @Volatile var index: I? = null
    var indexLease: AutoCloseable? = null
    @Volatile var vox: O? = null
    var voxLease: AutoCloseable? = null
    /** Publish the model and its package lock only after a successful, uncancelled open. */
    fun openIndex(lease: AutoCloseable?, load: () -> I, checkActive: () -> Unit): I {
        try {
            val loaded = load()
            try {
                checkActive()
            } catch (failure: Throwable) {
                loaded.close()
                throw failure
            }
            indexLease = lease
            index = loaded
            return loaded
        } catch (failure: Throwable) {
            lease?.close()
            throw failure
        }
    }
    fun useIndex() { vox?.close(); vox = null; voxLease?.close(); voxLease = null }
    fun useVox() { index?.close(); index = null; indexLease?.close(); indexLease = null }
    override fun close() { useIndex(); useVox() }
}

internal object TranslationRouting {
    /** Detection can produce the target language; no model or route is needed in that case. */
    inline fun translate(text: String, source: String, target: String, inference: () -> String): String =
        if (source == target) text else inference()
}
