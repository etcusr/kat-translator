package org.openoffline.translator.android.updates

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

internal class UpdateCancellation {
    private val stopped = AtomicBoolean(false)
    val isCancelled get() = stopped.get()
    @Volatile private var connection: HttpURLConnection? = null
    fun check() { if (stopped.get()) throw UpdateStopped() }
    fun attach(value: HttpURLConnection) {
        connection = value
        check()
    }
    fun detach() { connection = null }
    fun cancel() {
        stopped.set(true)
        val active = connection ?: return
        // Closing a blocked socket must not block the UI thread.
        Thread({ runCatching { active.disconnect() } }, "kat-update-cancel").start()
    }
}

/** Fixed HTTPS endpoints, no credentials, no automatic redirects, and bounded byte counts. */
internal class UpdateClient(
    private val connect: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection }
) {
    fun check(token: UpdateCancellation): UpdateRelease =
        transfer(URI(UpdateChannel.FEED), false, token) { conn ->
            val length = conn.getHeaderFieldLong("Content-Length", -1)
            if (length > UpdateChannel.MAX_FEED_BYTES) throw UpdateIntegrityFailure()
            val out = ByteArrayOutputStream()
            conn.inputStream.buffered().use { input ->
                val buffer = ByteArray(4096)
                while (true) {
                    token.check()
                    val count = input.read(buffer)
                    if (count < 0) break
                    if (out.size() + count > UpdateChannel.MAX_FEED_BYTES) throw UpdateIntegrityFailure()
                    out.write(buffer, 0, count)
                }
            }
            if (length >= 0 && length != out.size().toLong()) throw UpdateIntegrityFailure()
            try { UpdateChannel.parse(out.toString(Charsets.UTF_8.name())) }
            catch (_: Exception) { throw UpdateIntegrityFailure() }
        }

    fun download(release: UpdateRelease, destination: File, token: UpdateCancellation, progress: (Long) -> Unit) {
        var complete = false
        try {
            transfer(URI(release.url), true, token) { conn ->
                val contentLength = conn.getHeaderFieldLong("Content-Length", -1)
                if (contentLength >= 0 && contentLength != release.size) throw UpdateIntegrityFailure()
                conn.inputStream.buffered().use { input ->
                    FileOutputStream(destination).use { output ->
                        copyVerified(input, output, release, token, progress)
                        output.fd.sync()
                    }
                }
            }
            token.check()
            complete = true
        } finally {
            if (!complete) destination.delete()
        }
    }

    private fun <T> transfer(initial: URI, asset: Boolean, token: UpdateCancellation, read: (HttpURLConnection) -> T): T {
        var uri = initial
        var redirects = 0
        while (true) {
            token.check()
            val conn = connect(uri.toURL()).apply {
                connectTimeout = 20_000
                readTimeout = 20_000
                instanceFollowRedirects = false
                useCaches = false
                setRequestProperty("Accept-Encoding", "identity")
                setRequestProperty("Cache-Control", "no-cache")
            }
            try {
                token.attach(conn)
                val response = conn.responseCode
                if (response in setOf(301, 302, 303, 307, 308)) {
                    // GitHub releases may redirect once to the signed CDN URL; feeds never redirect.
                    if (!asset || ++redirects > 2) throw UpdateIntegrityFailure()
                    val next = try { uri.resolve(conn.getHeaderField("Location") ?: throw UpdateIntegrityFailure()) }
                    catch (_: IllegalArgumentException) { throw UpdateIntegrityFailure() }
                    if (!UpdateChannel.allowedAssetRedirect(next)) throw UpdateIntegrityFailure()
                    uri = next
                    continue
                }
                if (response != HttpURLConnection.HTTP_OK) throw IOException("Update HTTP $response")
                val encoding = conn.getHeaderField("Content-Encoding")
                if (encoding != null && !encoding.equals("identity", true)) throw UpdateIntegrityFailure()
                return read(conn)
            } finally {
                conn.disconnect()
                token.detach()
            }
        }
    }
}

/** Check the bytes again while copying them into the platform installer session. */
internal fun copyVerified(
    input: InputStream,
    output: OutputStream?,
    release: UpdateRelease,
    token: UpdateCancellation,
    progress: (Long) -> Unit = {}
) {
    val digest = MessageDigest.getInstance("SHA-256")
    var written = 0L
    val buffer = ByteArray(256 * 1024)
    while (true) {
        token.check()
        val count = input.read(buffer)
        if (count < 0) break
        if (written + count > release.size) throw UpdateIntegrityFailure()
        digest.update(buffer, 0, count)
        output?.write(buffer, 0, count)
        written += count
        progress(written)
    }
    token.check()
    val hex = digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
    if (written != release.size || hex != release.sha256) throw UpdateIntegrityFailure()
}
