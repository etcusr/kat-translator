package org.openoffline.translator.android.updates

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.security.MessageDigest

class DownloadedUpdateTest {
    @get:Rule val folder = TemporaryFolder()
    private val bytes = "APK with the expected signer".toByteArray()
    private val release = UpdateRelease("0.7.8", 38, 31, bytes.size.toLong(),
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) },
        mapOf("ru" to "Тест\nВторая строка.", "en" to "Offline update."))

    private fun saved(): File = folder.newFolder().also { directory ->
        val cache = DownloadedUpdate(directory) { _, value -> assertEquals(release, value) }
        cache.apk.writeBytes(bytes)
        cache.complete(release)
    }

    @Test fun restartedProcessRevalidatesAndReusesCompletedDownloadUntilExplicitDeletion() {
        val directory = saved()
        var checks = 0
        repeat(2) {
            val fresh = DownloadedUpdate(directory) { file, value ->
                checks++
                assertEquals(release, value)
                assertArrayEquals(bytes, file.readBytes())
            }
            assertEquals(release, fresh.restore())
        }
        assertEquals(2, checks)
        val fresh = DownloadedUpdate(directory) { _, _ -> fail("There is no longer an APK") }
        fresh.clear()
        assertNull(fresh.restore())
        assertFalse(directory.exists())
    }

    @Test fun recheckKeepsTheSameApkAndUpdatedNotesButRejectsChangedBytesOrNewerBuild() {
        val edited = release.copy(notes = mapOf("en" to "Updated notes"))
        assertEquals(edited, release.reuseFor(edited, 37))
        assertEquals(release, release.reuseFor(release.copy(versionCode = 37), 37))
        assertNull(release.reuseFor(release, 38))
        assertNull(release.reuseFor(release.copy(versionCode = 39), 37))
        assertNull(release.reuseFor(release.copy(sha256 = "f".repeat(64)), 37))
        assertNull(release.reuseFor(release.copy(size = 1L), 37))
    }

    @Test fun unfinishedOrUnverifiedFileNeverBecomesInstallable() {
        val cache = DownloadedUpdate(folder.newFolder()) { _, _ -> throw UpdateIntegrityFailure() }
        cache.apk.writeBytes(bytes)
        assertThrows(UpdateIntegrityFailure::class.java) { cache.complete(release) }
        assertNull(cache.restore())
        assertFalse(cache.directory.exists())
    }

    @Test fun alteredTruncatedOrMissingApkIsDiscarded() {
        for (replacement in listOf(bytes.reversedArray(), bytes.copyOf(3), null)) {
            val cache = DownloadedUpdate(saved()) { _, _ -> }
            if (replacement == null) cache.apk.delete() else cache.apk.writeBytes(replacement)
            assertNull(cache.restore())
            assertFalse(cache.directory.exists())
        }
    }

    @Test fun failedArchiveRevalidationDiscardsPreviouslyVerifiedBytes() {
        val cache = DownloadedUpdate(saved()) { _, _ -> throw UpdateIntegrityFailure() }
        assertNull(cache.restore())
        assertFalse(cache.directory.exists())
    }

    @Test fun missingInvalidOrForeignMetadataCannotRestoreTheDownload() {
        for (edit in listOf<(String) -> String>({ "" }, { "{" }, { " ".repeat(UpdateChannel.MAX_FEED_BYTES + 1) },
            { it.replace(UpdateChannel.PACKAGE, "other.package") })) {
            val cache = DownloadedUpdate(saved()) { _, _ -> fail("Invalid descriptor must be rejected") }
            val descriptor = File(cache.directory, "release.json")
            descriptor.writeText(edit(descriptor.readText()))
            assertNull(cache.restore())
            assertFalse(cache.directory.exists())
        }
    }
}
