package org.openoffline.translator.android.history

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption

/** Only the named attachments of this row can be opened or removed. */
internal class HistoryMedia(private val directory: File) {
    fun attachment(id: String, name: String?, suffix: String): String? {
        if (name.isNullOrEmpty() || name != id + suffix || id.isBlank() || id.startsWith('.')) return null
        return file(name)?.name
    }

    fun file(name: String?): File? {
        if (name.isNullOrBlank() || name != File(name).name || '\u0000' in name ||
            (!name.endsWith(".png") && !name.endsWith(".wav"))) return null
        val path = File(directory, name)
        return path.takeIf { Files.isRegularFile(it.toPath(), LinkOption.NOFOLLOW_LINKS) }
    }

    /** Export away from the destination. An interruption must leave a prior clip intact. */
    fun writeAudio(name: String, write: (File) -> Unit, checkActive: () -> Unit): String {
        require(name.endsWith(".wav") && name == File(name).name)
        val temporary = File.createTempFile("clip-", ".partial", directory)
        try {
            write(temporary)
            check(temporary.length() > 0) { "Empty audio file" }
            checkActive()
            check(temporary.renameTo(File(directory, name))) { "Could not save audio" }
            return name
        } finally {
            temporary.delete()
        }
    }
}
