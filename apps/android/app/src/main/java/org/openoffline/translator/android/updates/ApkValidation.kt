package org.openoffline.translator.android.updates

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipFile

internal data class ApkIdentity(
    val packageName: String,
    val version: String,
    val versionCode: Long,
    val minSdk: Int,
    val signerSha256: Set<String>,
    val abis: Set<String>
)

internal fun verifyUpdateIdentity(current: ApkIdentity, candidate: ApkIdentity, release: UpdateRelease, sdk: Int, abis: Set<String>) {
    if (current.packageName != UpdateChannel.PACKAGE || candidate.packageName != current.packageName ||
        UpdateChannel.eligibility(release, current.versionCode, sdk, abis) != UpdateEligibility.Newer ||
        candidate.versionCode != release.versionCode || candidate.version != release.version ||
        candidate.minSdk != release.minSdk || candidate.abis != setOf(UpdateChannel.ABI) ||
        current.signerSha256.isEmpty() || candidate.signerSha256 != current.signerSha256
    ) throw UpdateIntegrityFailure()
}

/** PackageManager checks archive certificates; PackageInstaller independently enforces the installed signer. */
internal class ApkValidation(private val context: Context) {
    private val manager get() = context.packageManager

    @Suppress("DEPRECATION")
    fun current(): ApkIdentity =
        identity(manager.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES), emptySet())

    @Suppress("DEPRECATION")
    fun verify(file: File, release: UpdateRelease) {
        if (!file.isFile || file.length() != release.size) throw UpdateIntegrityFailure()
        verifyUpdateIdentity(current(), inspect(file), release, Build.VERSION.SDK_INT, Build.SUPPORTED_ABIS.toSet())
    }

    @Suppress("DEPRECATION")
    fun inspect(file: File): ApkIdentity {
        val info = manager.getPackageArchiveInfo(file.absolutePath, PackageManager.GET_SIGNING_CERTIFICATES)
            ?: throw UpdateIntegrityFailure()
        val abis = ZipFile(file).use { zip ->
            zip.entries().asSequence().filter { !it.isDirectory && it.name.startsWith("lib/") && it.name.endsWith(".so") }
                .map { it.name.split('/').getOrNull(1).orEmpty() }.toSet()
        }
        return identity(info, abis)
    }

    private fun identity(info: PackageInfo, abis: Set<String>): ApkIdentity {
        val signers = info.signingInfo?.apkContentsSigners.orEmpty().map { signature ->
            MessageDigest.getInstance("SHA-256").digest(signature.toByteArray())
                .joinToString("") { "%02x".format(it.toInt() and 255) }
        }.toSet()
        val app = info.applicationInfo ?: throw UpdateIntegrityFailure()
        return ApkIdentity(info.packageName, info.versionName.orEmpty(), info.longVersionCode, app.minSdkVersion, signers, abis)
    }
}
