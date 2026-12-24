package org.openoffline.translator.android.updates

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.net.URI

class UpdateManifestTest {
    private fun manifest() = JSONObject().apply {
        put("schema", 1); put("channel", "stable"); put("platform", "android")
        put("package", UpdateChannel.PACKAGE); put("version", "0.7.2"); put("versionCode", 32)
        put("minSdk", 31); put("abi", "arm64-v8a"); put("size", 547_765_541)
        put("sha256", "a".repeat(64)); put("url", UpdateChannel.apkUrl("0.7.2"))
        put("notes", JSONObject().put("en", "Faster offline translation.").put("ru", "Offline update."))
    }

    @Test fun versionCodeAndDeviceAreStrict() {
        val release = UpdateChannel.parse(manifest().toString())
        assertEquals(32L, release.versionCode)
        assertEquals("Offline update.", release.note("ru"))
        assertEquals("Faster offline translation.", release.note("tr"))
        assertEquals(UpdateEligibility.Newer, UpdateChannel.eligibility(release, 31, 36, setOf("arm64-v8a")))
        assertEquals(UpdateEligibility.UpToDate, UpdateChannel.eligibility(release, 32, 36, setOf("arm64-v8a")))
        assertEquals(UpdateEligibility.UpToDate, UpdateChannel.eligibility(release, 33, 36, setOf("arm64-v8a")))
        assertEquals(UpdateEligibility.Incompatible, UpdateChannel.eligibility(release, 31, 30, setOf("arm64-v8a")))
        assertEquals(UpdateEligibility.Incompatible, UpdateChannel.eligibility(release, 31, 36, setOf("x86_64")))
    }

    @Test fun rejectsWrongChannelMalformedNumbersAndUntrustedURLs() {
        val changes = listOf(
            "schema" to 2, "channel" to "beta", "platform" to "mac", "package" to "other.app",
            "version" to "../0.7.2", "versionCode" to "32", "versionCode" to 32.5,
            "versionCode" to 0, "minSdk" to 30, "abi" to "x86_64",
            "size" to -1, "size" to (UpdateChannel.MAX_APK_BYTES + 1), "sha256" to "wrong",
            "url" to "http://github.com/etcusr/kat-translator/releases/download/android-v0.7.2/kat-translator-0.7.2-arm64.apk",
            "url" to "https://github.com.evil.example/etcusr/kat-translator/releases/download/android-v0.7.2/kat-translator-0.7.2-arm64.apk",
            "url" to "https://github.com/other/project/releases/download/android-v0.7.2/kat-translator-0.7.2-arm64.apk",
            "extra" to "unexpected"
        )
        for ((key, value) in changes) {
            assertThrows("must reject $key=$value", Exception::class.java) {
                UpdateChannel.parse(manifest().put(key, value).toString())
            }
        }
        assertThrows(Exception::class.java) { UpdateChannel.parse(manifest().apply { remove("sha256") }.toString()) }
        assertThrows(Exception::class.java) { UpdateChannel.parse(" ".repeat(UpdateChannel.MAX_FEED_BYTES + 1)) }
        assertThrows(Exception::class.java) { UpdateChannel.parse(manifest().toString() + " extra") }
    }

    @Test fun notesMustBeBoundedPlainTextWithoutUrls() {
        for (notes in listOf(
            JSONObject().put("ru", "No English fallback"),
            JSONObject().put("en", "A".repeat(UpdateChannel.MAX_NOTE_BYTES + 1)),
            JSONObject().put("en", "https://other.example"),
            JSONObject().put("en", "<script>fixture</script>"),
            JSONObject().put("en", "\u202e"),
            JSONObject().put("en", "Valid").put("unknown", "Unrecognized")
        )) assertThrows(Exception::class.java) {
            UpdateChannel.parse(manifest().put("notes", notes).toString())
        }
    }

    @Test fun onlyExactHttpsReleaseAssetRedirectIsAllowed() {
        assertTrue(UpdateChannel.allowedAssetRedirect(URI("https://release-assets.githubusercontent.com/github-production-release-asset/1/2?signature=fixture")))
        for (url in listOf(
            "http://release-assets.githubusercontent.com/github-production-release-asset/1/2",
            "https://release-assets.githubusercontent.com.evil.example/github-production-release-asset/1/2",
            "https://release-assets.githubusercontent.com:8443/github-production-release-asset/1/2",
            "https://user@release-assets.githubusercontent.com/github-production-release-asset/1/2",
            "https://objects.githubusercontent.com/github-production-release-asset/1/2",
            "https://release-assets.githubusercontent.com/not-release-assets"
        )) assertFalse(url, UpdateChannel.allowedAssetRedirect(URI(url)))
    }

    @Test fun archiveIdentityRejectsWrongSignaturePackageVersionAndABI() {
        val release = UpdateChannel.parse(manifest().toString())
        val original = ApkIdentity(UpdateChannel.PACKAGE, "0.7.1", 31, 31, setOf("original"), setOf("arm64-v8a"))
        val candidate = original.copy(version = release.version, versionCode = release.versionCode)
        verifyUpdateIdentity(original, candidate, release, 36, setOf("arm64-v8a"))
        for (wrong in listOf(
            candidate.copy(signerSha256 = setOf("fake")),
            candidate.copy(signerSha256 = emptySet()),
            candidate.copy(signerSha256 = setOf("original", "fake")),
            candidate.copy(packageName = "another.app"),
            candidate.copy(versionCode = 31),
            candidate.copy(versionCode = 33),
            candidate.copy(version = "0.7.9"),
            candidate.copy(minSdk = 32),
            candidate.copy(abis = setOf("x86_64")),
            candidate.copy(abis = emptySet())
        )) assertThrows(UpdateIntegrityFailure::class.java) {
            verifyUpdateIdentity(original, wrong, release, 36, setOf("arm64-v8a"))
        }
        assertThrows(UpdateIntegrityFailure::class.java) {
            verifyUpdateIdentity(original.copy(signerSha256 = emptySet()), candidate, release, 36, setOf("arm64-v8a"))
        }
        assertThrows(UpdateIntegrityFailure::class.java) {
            verifyUpdateIdentity(original.copy(versionCode = 32), candidate, release, 36, setOf("arm64-v8a"))
        }
    }
}
