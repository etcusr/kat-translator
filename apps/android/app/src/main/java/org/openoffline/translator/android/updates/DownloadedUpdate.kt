package org.openoffline.translator.android.updates

import org.json.JSONObject
import java.io.File

/** Accessed only from the updater's serial worker. A descriptor marks a completed download. */
internal class DownloadedUpdate(
    val directory: File,
    private val verifyArchive: (File, UpdateRelease) -> Unit
) {
    val apk = File(directory, "update.apk")
    private val descriptor = File(directory, "release.json")

    fun clear() { directory.deleteRecursively() }

    /** UpdateClient already verified the full hash and size while writing the file. */
    fun complete(release: UpdateRelease) {
        verifyArchive(apk, release)
        val metadata = JSONObject().apply {
            put("schema", 1)
            put("channel", "stable")
            put("platform", "android")
            put("package", UpdateChannel.PACKAGE)
            put("abi", UpdateChannel.ABI)
            put("version", release.version)
            put("versionCode", release.versionCode)
            put("minSdk", release.minSdk)
            put("size", release.size)
            put("sha256", release.sha256)
            put("url", release.url)
            put("notes", JSONObject(release.notes))
        }
        val pending = File(directory, "release.tmp")
        pending.writeText(metadata.toString())
        if (!pending.renameTo(descriptor)) throw UpdateStorageFailure()
    }

    /** Recheck the APK offline after process death or a cancelled system installation. */
    fun restore(): UpdateRelease? {
        if (!directory.exists()) return null
        try {
            if (!descriptor.isFile || descriptor.length() !in 1L..UpdateChannel.MAX_FEED_BYTES.toLong())
                throw UpdateIntegrityFailure()
            val release = UpdateChannel.parse(descriptor.readText())
            if (!apk.isFile || apk.length() != release.size) throw UpdateIntegrityFailure()
            verifyArchive(apk, release)
            apk.inputStream().use { copyVerified(it, null, release, UpdateCancellation()) }
            return release
        } catch (_: Exception) {
            // Incomplete, damaged, incompatible or already installed.
            clear()
            return null
        }
    }
}

/** A stale response or edited release notes do not supersede a verified APK. */
internal fun UpdateRelease.reuseFor(latest: UpdateRelease, installedCode: Long): UpdateRelease? = when {
    versionCode <= installedCode -> null
    versionCode > latest.versionCode -> this
    copy(notes = latest.notes) == latest -> latest
    else -> null
}
