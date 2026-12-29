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
    /** The keyboard owns a single model per dictation. Keep its file leased
     * only while the matching runtime is alive. Never cache an interrupted run. */
    fun <R> withVox(retain: Boolean, acquire: () -> AutoCloseable, load: () -> O,
                    checkActive: () -> Unit, run: (O) -> R): R {
        useVox()
        var completed = false
        try {
            checkActive()
            if (vox == null) {
                voxLease = acquire()
                checkActive()
                vox = load()
                checkActive()
            }
            val result = run(checkNotNull(vox))
            checkActive()
            completed = true
            return result
        } finally {
            if (!completed || !retain) useIndex()
        }
    }

    fun useIndex() {
        val old = vox
        vox = null
        val lease = voxLease
        voxLease = null
        try { old?.close() } finally { lease?.close() }
    }
    fun useVox() {
        val old = index
        index = null
        val lease = indexLease
        indexLease = null
        try { old?.close() } finally { lease?.close() }
    }
    override fun close() { try { useIndex() } finally { useVox() } }
}

internal object TranslationRouting {
    /** Detection can produce the target language; no model or route is needed in that case. */
    inline fun translate(text: String, source: String, target: String, inference: () -> String): String =
        if (source == target) text else inference()
}
