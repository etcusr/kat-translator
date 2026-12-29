package org.openoffline.translator.android

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.UUID

/** An Android chooser can outlive the Activity that prepared its attachment. */
internal class ShareExports(private val directory: File) {
    fun prune(now: Long = System.currentTimeMillis()) {
        directory.listFiles()?.forEach { file ->
            if (file.name != "translation.png" && !owned.matches(file.name)) return@forEach
            if (!Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)) return@forEach
            val modified = file.lastModified()
            if (modified > 0 && modified <= now - KEEP_MILLIS) file.delete()
        }
    }

    /** The path is not granted to the receiver until writing and cancellation checks succeed. */
    fun create(extension: String, write: (File) -> Unit): File {
        require(extension == "png" || extension == "wav")
        check(directory.isDirectory || directory.mkdirs() || directory.isDirectory)
        val file = File(directory, "${UUID.randomUUID()}.$extension")
        var complete = false
        try {
            write(file)
            check(file.length() > 0)
            complete = true
            return file
        } finally {
            if (!complete) file.delete()
        }
    }

    private companion object {
        const val KEEP_MILLIS = 60 * 60 * 1000L
        val owned = Regex("[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}[.](?:wav|png)")
    }
}
