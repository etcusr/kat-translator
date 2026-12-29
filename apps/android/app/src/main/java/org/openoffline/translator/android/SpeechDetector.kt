package org.openoffline.translator.android

import android.content.Context
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

private const val detectorName = "silero_vad.onnx"
private val sharedDetector = SpeechDetectorCache()

internal fun speechDetector(context: Context): File =
    sharedDetector.prepare(File(context.noBackupFilesDir, detectorName)) {
        context.assets.open(detectorName).use { it.readBytes() }
    }

/** The recorder, IME and calibration share one file. Check it against the current APK
 * once per process. A cancelled copy must never become visible to a native reader. */
internal class SpeechDetectorCache {
    private var verified: File? = null
    private var size = 0L
    private var modified = 0L

    @Synchronized
    fun prepare(file: File, bundled: () -> ByteArray): File {
        if (file == verified && file.length() == size && file.lastModified() == modified) return file
        val bytes = bundled()
        check(bytes.isNotEmpty())
        if (!file.isFile || file.length() != bytes.size.toLong() || !file.readBytes().contentEquals(bytes)) {
            // Reuse a stale staging file after process death. Both paths are in the same directory.
            val staging = File(file.parentFile, file.name + ".part")
            try {
                staging.writeBytes(bytes)
                Files.move(staging.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING)
            } finally {
                staging.delete()
            }
        }
        size = bytes.size.toLong()
        modified = file.lastModified()
        verified = file
        return file
    }
}
