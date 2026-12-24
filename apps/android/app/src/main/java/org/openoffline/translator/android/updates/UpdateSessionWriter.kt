package org.openoffline.translator.android.updates

import android.content.pm.PackageInstaller
import java.io.File

/**
 * Writes already-validated bytes to an OS session. Caller owns the session ID and can commit or abandon it.
 * Production passes only UpdateChannel.PACKAGE after ApkValidation; the isolated fixture tests this same
 * transport with a synthetic package and synthetic key. The OS always requires a user action.
 */
internal fun stageUpdateSession(
    installer: PackageInstaller,
    packageName: String,
    apk: File,
    release: UpdateRelease,
    token: UpdateCancellation,
    onCreated: (Int) -> Unit = {},
    progress: (Long) -> Unit = {}
): Int {
    val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
        setAppPackageName(packageName)
        setSize(release.size)
        setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
    }
    token.check()
    val id = installer.createSession(params)
    try {
        // Persist ownership before opening/copying bytes, so an interrupted staging session is recoverable.
        onCreated(id)
        token.check()
        installer.openSession(id).use { session ->
            apk.inputStream().buffered().use { input ->
                session.openWrite("base.apk", 0, release.size).use { output ->
                    copyVerified(input, output, release, token, progress)
                    session.fsync(output)
                }
            }
        }
        token.check()
        return id
    } catch (error: Exception) {
        runCatching { installer.abandonSession(id) }
        throw error
    }
}
