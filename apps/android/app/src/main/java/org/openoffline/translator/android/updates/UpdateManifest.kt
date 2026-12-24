package org.openoffline.translator.android.updates

import org.json.JSONObject
import org.json.JSONTokener
import java.net.URI
import java.io.IOException

/** Only the official Android Direct channel is recognized. No server-controlled executable or arbitrary URL. */
internal object UpdateChannel {
    const val PACKAGE = "org.openoffline.translator.android"
    const val FEED = "https://etcusr.github.io/kat-translator/updates/android.json"
    private const val RELEASE_ROOT = "https://github.com/etcusr/kat-translator/releases/"
    const val ABI = "arm64-v8a"
    const val MIN_SDK = 31
    const val MAX_APK_BYTES = 2L * 1024 * 1024 * 1024
    const val MAX_FEED_BYTES = 16 * 1024
    private val versionPattern = Regex("(0|[1-9][0-9]{0,3})\\.(0|[1-9][0-9]{0,3})\\.(0|[1-9][0-9]{0,3})")
    private val digestPattern = Regex("[0-9a-f]{64}")
    private val noteLocales = setOf("en", "ru", "es", "tr")
    const val MAX_NOTE_BYTES = 2048

    private fun releaseNotes(json: JSONObject): Map<String, String> {
        val notes = json.get("notes") as? JSONObject ?: throw IllegalArgumentException("notes")
        val locales = notes.keys().asSequence().toSet()
        require("en" in locales && noteLocales.containsAll(locales))
        return locales.associateWith { locale ->
            val text = notes.get(locale) as? String ?: throw IllegalArgumentException("notes")
            require(text.isNotBlank() && text.length <= MAX_NOTE_BYTES &&
                text.toByteArray(Charsets.UTF_8).size <= MAX_NOTE_BYTES &&
                text.none { it.isISOControl() && it != '\n' } &&
                text.none { it in '\u202a'..'\u202e' || it in '\u2066'..'\u2069' || it == '<' || it == '>' } &&
                !Regex("(?i)(https?://|www\\.)").containsMatchIn(text))
            text.trim()
        }
    }
    private val keys = setOf("schema", "channel", "platform", "package", "version", "versionCode", "minSdk", "abi", "size", "sha256", "url", "notes")

    fun apkUrl(version: String): String {
        require(versionPattern.matches(version))
        return "${RELEASE_ROOT}download/android-v$version/kat-translator-$version-arm64.apk"
    }

    /** The observed GitHub Releases redirect target; no general githubusercontent subdomain wildcard. */
    fun allowedAssetRedirect(uri: URI): Boolean =
        uri.scheme == "https" && uri.host == "release-assets.githubusercontent.com" &&
            uri.rawUserInfo == null && uri.port == -1 && uri.rawFragment == null &&
            uri.rawPath?.startsWith("/github-production-release-asset") == true

    fun parse(text: String): UpdateRelease {
        require(text.toByteArray(Charsets.UTF_8).size <= MAX_FEED_BYTES)
        val reader = JSONTokener(text)
        val json = reader.nextValue() as? JSONObject ?: throw IllegalArgumentException("descriptor")
        require(reader.nextClean() == '\u0000')
        require(json.keys().asSequence().toSet() == keys)
        fun string(key: String) = json.get(key) as? String ?: throw IllegalArgumentException(key)
        fun number(key: String): Long = when (val value = json.get(key)) {
            is Int -> value.toLong()
            is Long -> value
            else -> throw IllegalArgumentException(key)
        }
        require(number("schema") == 1L)
        require(string("channel") == "stable" && string("platform") == "android")
        require(string("package") == PACKAGE && string("abi") == ABI)
        val version = string("version")
        require(versionPattern.matches(version))
        val versionCode = number("versionCode")
        val minSdk = number("minSdk")
        val size = number("size")
        val sha256 = string("sha256")
        require(versionCode in 1L..Int.MAX_VALUE.toLong())
        require(minSdk in MIN_SDK.toLong()..Int.MAX_VALUE.toLong())
        require(size in 1L..MAX_APK_BYTES)
        require(digestPattern.matches(sha256))
        require(string("url") == apkUrl(version))
        return UpdateRelease(version, versionCode, minSdk.toInt(), size, sha256, releaseNotes(json))
    }

    /** Never offer or install an equal/older build, even if server metadata is replayed. */
    fun eligibility(release: UpdateRelease, installedCode: Long, sdk: Int, abis: Set<String>): UpdateEligibility =
        when {
            release.versionCode <= installedCode -> UpdateEligibility.UpToDate
            sdk < release.minSdk || ABI !in abis -> UpdateEligibility.Incompatible
            else -> UpdateEligibility.Newer
        }
}

internal data class UpdateRelease(val version: String, val versionCode: Long, val minSdk: Int, val size: Long, val sha256: String, val notes: Map<String, String> = emptyMap()) {
    val url: String get() = UpdateChannel.apkUrl(version)
    fun note(language: String): String = notes[language] ?: notes["en"].orEmpty()
}
internal enum class UpdateEligibility { Newer, UpToDate, Incompatible }

internal class UpdateIntegrityFailure : IOException()
internal class UpdateStopped : IOException()
internal class UpdateStorageFailure : IOException()
