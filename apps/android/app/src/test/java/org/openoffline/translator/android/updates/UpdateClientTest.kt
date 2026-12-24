package org.openoffline.translator.android.updates

import org.junit.Assert.*
import org.json.JSONObject
import org.junit.Test
import org.junit.Rule
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

class UpdateClientTest {
    @get:Rule val folder = TemporaryFolder()
    private val payload = "signed APK fixture bytes".toByteArray()
    private val release = UpdateRelease("0.7.2", 32, 31, payload.size.toLong(),
        MessageDigest.getInstance("SHA-256").digest(payload).joinToString("") { "%02x".format(it.toInt() and 255) })
    private val cdn = "https://release-assets.githubusercontent.com/github-production-release-asset/1/2?token=fixture"
    private class Response(url: URL, val status: Int = 200, val bytes: ByteArray = byteArrayOf(),
                           val headers: Map<String, String> = emptyMap()) : HttpURLConnection(url) {
        override fun connect() {}
        override fun disconnect() {}
        override fun usingProxy() = false
        override fun getResponseCode() = status
        override fun getHeaderField(name: String?) = headers[name]
        override fun getInputStream() = ByteArrayInputStream(bytes)
    }

    @Test fun validManifestIsReadOnlyFromFixedFeed() {
        val json = JSONObject().apply {
            put("schema", 1); put("channel", "stable"); put("platform", "android")
            put("package", UpdateChannel.PACKAGE); put("version", release.version)
            put("versionCode", release.versionCode); put("minSdk", release.minSdk)
            put("abi", UpdateChannel.ABI); put("size", release.size); put("sha256", release.sha256)
            put("url", release.url); put("notes", JSONObject().put("en", "Offline performance improvements."))
        }.toString().toByteArray()
        val seen = mutableListOf<String>()
        val fetched = UpdateClient { url ->
            seen += url.toString()
            Response(url, bytes = json, headers = mapOf("Content-Length" to json.size.toString()))
        }.check(UpdateCancellation())
        assertEquals(listOf(UpdateChannel.FEED), seen)
        assertEquals(release.sha256, fetched.sha256)
        assertEquals("Offline performance improvements.", fetched.note("tr"))
    }

    @Test fun exactBytesDownloadedThroughOnlyApprovedRedirect() {
        val seen = mutableListOf<String>()
        val client = UpdateClient { url ->
            seen += url.toString()
            if (url.toString() == release.url) Response(url, 302, headers = mapOf("Location" to cdn))
            else Response(url, bytes = payload, headers = mapOf("Content-Length" to payload.size.toString()))
        }
        val destination = folder.newFile()
        val progress = mutableListOf<Long>()
        client.download(release, destination, UpdateCancellation(), { progress += it })
        assertArrayEquals(payload, destination.readBytes())
        assertEquals(listOf(release.url, cdn), seen)
        assertEquals(payload.size.toLong(), progress.last())
    }

    @Test fun tamperedTruncatedOversizedAndNetworkFailureRemoveFile() {
        val changed = payload.clone().apply { this[0] = 0 }
        for (bytes in listOf(changed, payload.copyOf(payload.size - 1), payload + 0.toByte())) {
            val client = UpdateClient { url -> Response(url, bytes = bytes) }
            val destination = folder.newFile()
            assertThrows(UpdateIntegrityFailure::class.java) {
                client.download(release, destination, UpdateCancellation()) {}
            }
            assertFalse(destination.exists())
        }
        val destination = folder.newFile()
        assertThrows(IOException::class.java) {
            UpdateClient { url -> Response(url, 503) }.download(release, destination, UpdateCancellation()) {}
        }
        assertFalse(destination.exists())
    }

    @Test fun untrustedRedirectRejectedBeforeConnectingToTargetAndFeedNeverRedirects() {
        var requests = 0
        val client = UpdateClient { url ->
            requests++
            Response(url, 302, headers = mapOf("Location" to "https://other.example/file"))
        }
        assertThrows(UpdateIntegrityFailure::class.java) {
            client.download(release, folder.newFile(), UpdateCancellation()) {}
        }
        assertEquals(1, requests)
        assertThrows(UpdateIntegrityFailure::class.java) { client.check(UpdateCancellation()) }
        assertEquals(2, requests)
    }

    @Test fun oversizedFeedAndCancellationFailClosed() {
        val client = UpdateClient { url ->
            assertEquals(UpdateChannel.FEED, url.toString())
            Response(url, bytes = ByteArray(UpdateChannel.MAX_FEED_BYTES + 1))
        }
        assertThrows(UpdateIntegrityFailure::class.java) { client.check(UpdateCancellation()) }
        assertThrows(UpdateStopped::class.java) {
            client.check(UpdateCancellation().apply { cancel() })
        }
    }

    @Test fun sessionCopyChecksSameBytesAgain() {
        val out = ByteArrayOutputStream()
        copyVerified(ByteArrayInputStream(payload), out, release, UpdateCancellation())
        assertArrayEquals(payload, out.toByteArray())
        assertThrows(UpdateIntegrityFailure::class.java) {
            copyVerified(ByteArrayInputStream(payload.copyOf(payload.size - 1)), ByteArrayOutputStream(), release, UpdateCancellation())
        }
    }
}
