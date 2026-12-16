package org.openoffline.translator.inference

import java.io.Closeable

internal object VoxNative {
    init { System.loadLibrary("kat_vox") }
    external fun open(path: ByteArray): Long
    external fun run(handle: Long, text: ByteArray, from: ByteArray, to: ByteArray, metrics: DoubleArray): ByteArray?
    external fun cancel(handle: Long)
    external fun close(handle: Long)
}

/** Loading, inference and disposal belong to the same worker. Cancel may run on the UI thread. */
class VoxEngine(path: String) : Closeable {
    private var handle = VoxNative.open(path.encodeToByteArray()).also { check(it != 0L) { "VoxNexus" } }

    data class Result(val text: String, val firstSeconds: Double)
    fun translate(text: String, from: String, to: String): Result? {
        check(handle != 0L)
        require(text.isNotBlank() && '\u0000' !in text)
        val metrics = doubleArrayOf(-1.0, 0.0)
        val output = VoxNative.run(handle, text.encodeToByteArray(), from.encodeToByteArray(), to.encodeToByteArray(), metrics)
        return when (metrics[0].toInt()) {
            5 -> null // Retry both halves. Never accept truncated output.
            7 -> throw java.util.concurrent.CancellationException()
            0 -> Result(checkNotNull(output).decodeToString(throwOnInvalidSequence = true).trim().also {
                check(it.isNotBlank())
            }, metrics[1])
            else -> error("VoxNexus (${metrics[0].toInt()})")
        }
    }
    @Synchronized fun cancel() { if (handle != 0L) VoxNative.cancel(handle) }
    @Synchronized override fun close() { if (handle != 0L) VoxNative.close(handle); handle = 0L }
}
