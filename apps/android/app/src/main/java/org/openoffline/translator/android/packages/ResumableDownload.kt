package org.openoffline.translator.android.packages

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

internal class DownloadStopped : IOException()

/** Pinned size/hash are authoritative; Range/ETag only accelerate recovery. */
internal class ResumableDownload(
    private val allowHttpForTests: Boolean = false,
    private val openConnection: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection },
    private val checkNetwork: () -> Unit = {},
) {
    @Volatile private var connection: HttpURLConnection? = null
    fun disconnect() { connection?.disconnect() }

    fun download(part: PackagePart, file: File, check: () -> Unit, progress: (Long) -> Unit) {
        file.parentFile!!.mkdirs()
        if (file.length() == part.byteCount) return
        var lastError: IOException? = null
        repeat(3) { attempt ->
            check()
            try { transfer(part, file, check, progress); return }
            catch (stop: DownloadStopped) { throw stop }
            catch (error: PackageIntegrityException) { throw error }
            catch (error: IOException) {
                lastError = error; check()
                // A disconnect while waiting for EOF may follow the very last
                // write. Flush those bytes and let the normal SHA-256 check
                // decide, without requesting an empty range or a second copy.
                if (file.isFile && file.length() == part.byteCount) {
                    FileOutputStream(file, true).use { it.fd.sync() }
                    check()
                    return
                }
                if (attempt < 2) repeat(5 * (attempt + 1)) { check(); Thread.sleep(100) }
            }
        }
        throw requireNotNull(lastError)
    }

    // If-Range requires a strong entity tag. A missing or weak tag still
    // permits a byte range followed by the repository's pinned hash check.
    private fun strongTag(value: String?): String? = value?.takeIf { tag ->
        tag.length in 2..4096 && tag.first() == '"' && tag.last() == '"' &&
            (1 until tag.lastIndex).all { tag[it] == '!' || tag[it] in '#'..'~' }
    }

    private fun transfer(part: PackagePart, file: File, check: () -> Unit, progress: (Long) -> Unit) {
        var url = URL(part.remoteURL)
        var offset = file.length().takeIf { it < part.byteCount } ?: 0L
        val tagFile = File(file.path + ".etag")
        val etag = strongTag(tagFile.takeIf { offset > 0 && it.isFile && it.length() <= 4096 }?.readText())
        var redirects = 0
        while (true) {
            check()
            require(url.protocol == "https" || (allowHttpForTests && url.protocol == "http")) { "Разрешены только HTTPS-загрузки" }
            val conn = openConnection(url).apply {
                connectTimeout = 30_000; readTimeout = 30_000; instanceFollowRedirects = false
                setRequestProperty("Accept-Encoding", "identity")
                if (offset > 0) {
                    setRequestProperty("Range", "bytes=$offset-")
                    if (etag != null) setRequestProperty("If-Range", etag)
                }
            }
            connection = conn
            try {
                val response = conn.responseCode
                if (response in listOf(301, 302, 303, 307, 308)) {
                    if (++redirects > 8) throw IOException("Слишком много перенаправлений")
                    url = URL(url, conn.getHeaderField("Location") ?: throw IOException("Нет адреса перенаправления"))
                    continue
                }
                if (response == 416 && offset > 0) {
                    // Retry once without the rejected Range or its validator.
                    offset = 0L
                    continue
                }
                if (response != 200 && response != 206) throw IOException("Сервер вернул HTTP $response")
                val responseTag = conn.getHeaderField("ETag")
                if (response == 206) {
                    val range = Regex("bytes (\\d+)-(\\d+)/(\\d+)").matchEntire(conn.getHeaderField("Content-Range").orEmpty())
                        ?: throw PackageIntegrityException("Сервер вернул неверный диапазон")
                    val (start, end, total) = range.destructured
                    if (start.toLongOrNull() != offset || total.toLongOrNull() != part.byteCount || end.toLongOrNull() != part.byteCount - 1)
                        throw PackageIntegrityException("Сервер вернул другой файл")
                    if (offset > 0 && etag != null && responseTag != null && etag != responseTag) {
                        // Never combine bytes from two known different representations.
                        offset = 0L
                        continue
                    }
                }
                val append = response == 206 && offset > 0
                var copied = if (append) offset else 0L
                val expected = part.byteCount - copied
                val length = conn.getHeaderFieldLong("Content-Length", -1)
                if (length >= 0 && length != expected) throw PackageIntegrityException("Размер ответа не совпадает с каталогом")
                conn.inputStream.use { input ->
                    val buffer = ByteArray(256 * 1024)
                    fun readChunk(): Int {
                        check()
                        checkNetwork()
                        val n = input.read(buffer)
                        check()
                        if (n > part.byteCount - copied) throw PackageIntegrityException("Ответ больше ожидаемого файла")
                        return n
                    }
                    // A server can ignore Range. Do not truncate a usable partial
                    // or replace its ETag on a pause or failure before any bytes arrive.
                    var n = readChunk()
                    if (n <= 0) throw IOException("Загрузка прервалась. Можно продолжить")
                    FileOutputStream(file, append).use { output ->
                        val tag = strongTag(responseTag) ?: etag?.takeIf { append && responseTag == null }
                        if (tag != null) tagFile.writeText(tag) else tagFile.delete()
                        while (n > 0) {
                            output.write(buffer, 0, n); copied += n; progress(copied)
                            n = readChunk()
                        }
                        output.fd.sync()
                    }
                }
                if (copied != part.byteCount) throw IOException("Загрузка прервалась. Можно продолжить")
                return
            } finally { conn.disconnect(); connection = null }
        }
    }
}
