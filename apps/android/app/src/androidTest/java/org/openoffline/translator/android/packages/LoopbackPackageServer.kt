package org.openoffline.translator.android.packages

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.Closeable
import java.net.InetAddress
import java.net.Proxy
import java.net.Socket
import java.net.URL
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import kotlin.concurrent.thread

/** Serve one pinned file on emulator loopback. No manifest exceptions or global TLS changes. */
internal class LoopbackPackageServer(private val failRetries: Boolean) : Closeable {
    val bytes = ByteArray(512 * 1024) { (it * 19 + 7).toByte() }
    val cut = 128 * 1024
    val ranges = CopyOnWriteArrayList<Pair<String?, String?>>()
    val release = CountDownLatch(1)
    private val failure = AtomicReference<Throwable>()
    private val alias = "kat-loopback-" + UUID.randomUUID()
    private val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private val server = try {
        KeyPairGenerator.getInstance("EC", "AndroidKeyStore").apply {
            initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                // Conscrypt passes an already hashed handshake to the keystore for signing.
                .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_NONE)
                .build())
            generateKeyPair()
        }
        val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(keys, null) }
        SSLContext.getInstance("TLS").apply { init(managers.keyManagers, null, null) }
            .serverSocketFactory.createServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
    } catch (error: Throwable) {
        keys.deleteEntry(alias)
        throw error
    }
    private val certificate = keys.getCertificate(alias)
    private val client by lazy {
        val trust = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
            load(null)
            setCertificateEntry(alias, certificate)
        }
        val managers = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(trust) }
        SSLContext.getInstance("TLS").apply { init(null, managers.trustManagers, null) }.socketFactory
    }
    private val address = "https://127.0.0.1:" + server.localPort + "/model.bin"
    val pack = run {
        val digest = PackageIntegrity.hex(MessageDigest.getInstance("SHA-256").digest(bytes))
        val part = PackagePart("fixture", "model.bin", address, bytes.size.toLong(), digest)
        OfflinePackage("fixture", "Fixture", PackageCategory.OCR, "ocr", setOf("en"), PackageKind.FILE,
            listOf(part), listOf(PackageEntry(part.path, part.byteCount, digest)))
    }
    fun connect(url: URL): HttpsURLConnection {
        check(url.toExternalForm() == address)
        return (url.openConnection(Proxy.NO_PROXY) as HttpsURLConnection).apply {
            sslSocketFactory = client
            setHostnameVerifier { host, session ->
                host == "127.0.0.1" && session.peerCertificates.singleOrNull() == certificate
            }
        }
    }
    private val worker = thread(name = "kat-test-loopback", isDaemon = true) {
        try {
            while (!server.isClosed) server.accept().use(::serve)
        } catch (error: Throwable) {
            if (!server.isClosed) failure.set(error)
        }
    }

    private fun serve(socket: Socket) {
        socket.soTimeout = 10_000
        val input = socket.getInputStream().bufferedReader(Charsets.US_ASCII)
        check(input.readLine() == "GET /model.bin HTTP/1.1")
        val headers = generateSequence { input.readLine() }.takeWhile(String::isNotEmpty)
            .associate { it.substringBefore(':').lowercase() to it.substringAfter(':').trim() }
        val range = headers["range"]
        ranges.add(range to headers["if-range"])
        val index = ranges.size
        val output = socket.getOutputStream()
        fun header(value: String) = output.write((value + "\r\n").toByteArray(Charsets.US_ASCII))
        if (failRetries && index in 2..3) {
            header("HTTP/1.1 503 Service Unavailable")
            header("Content-Length: 0")
            header("Connection: close")
            header("")
            output.flush()
            return
        }
        val start = range?.removePrefix("bytes=")?.removeSuffix("-")?.toInt() ?: 0
        if (start > 0) {
            header("HTTP/1.1 206 Partial Content")
            header("Content-Range: bytes $start-" + bytes.lastIndex + "/" + bytes.size)
        } else header("HTTP/1.1 200 OK")
        header("Content-Length: " + (bytes.size - start))
        header("ETag: \"fixture-v1\"")
        header("Connection: close")
        header("")
        output.write(bytes, start, (if (index == 1) cut else bytes.size) - start)
        output.flush()
        // Keep the first request active for repeated taps. Then close early to force recovery.
        if (index == 1) check(release.await(20, TimeUnit.SECONDS))
    }

    fun checkServer() { failure.get()?.let { throw AssertionError("Loopback server failed", it) } }

    override fun close() {
        release.countDown()
        try {
            server.close()
            worker.join(12_000)
            check(!worker.isAlive)
            checkServer()
        } finally {
            keys.deleteEntry(alias)
        }
    }
}
