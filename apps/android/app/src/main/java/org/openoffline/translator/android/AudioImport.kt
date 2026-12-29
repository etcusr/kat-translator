package org.openoffline.translator.android

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock

/** Release the codec and extractor before allocating the final mono recording. */
object AudioImport {
    fun decode(context: Context, uri: Uri, cancelled: () -> Boolean): FloatArray =
        AudioImportPcm.decode(context.cacheDir, cancelled) { pcm ->
            val extractor = MediaExtractor()
            try {
                extractor.setDataSource(context, uri, null)
                val track = (0 until extractor.trackCount).firstOrNull {
                    extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
                } ?: error("No audio track")
                extractor.selectTrack(track)
                val format = extractor.getTrackFormat(track)
                check(!cancelled()) { "Cancelled" }
                val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
                try {
                    decoder.configure(format, null, null, 0)
                    decoder.start()
                    decodeTrack(extractor, decoder, format, pcm, cancelled)
                } finally {
                    try { decoder.stop() } catch (_: Exception) {}
                    decoder.release()
                }
            } finally {
                extractor.release()
            }
        }

    private fun decodeTrack(
        extractor: MediaExtractor, decoder: MediaCodec, format: MediaFormat,
        pcm: AudioImportPcm, cancelled: () -> Boolean,
    ) {
        var outputFormat = format
        var inputDone = false
        var lastProgress = SystemClock.elapsedRealtime()
        val info = MediaCodec.BufferInfo()
        while (true) {
            check(!cancelled()) { "Cancelled" }
            check(SystemClock.elapsedRealtime() - lastProgress < 30_000) { "Audio decoder stopped responding" }
            if (!inputDone) {
                val index = decoder.dequeueInputBuffer(10_000)
                if (index >= 0) {
                    val buffer = decoder.getInputBuffer(index)!!
                    val n = extractor.readSampleData(buffer, 0)
                    if (n < 0) {
                        decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        decoder.queueInputBuffer(index, 0, n, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                    lastProgress = SystemClock.elapsedRealtime()
                }
            }
            val index = decoder.dequeueOutputBuffer(info, 10_000)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                outputFormat = decoder.outputFormat
                lastProgress = SystemClock.elapsedRealtime()
            } else if (index >= 0) {
                try {
                    if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                        val buffer = decoder.getOutputBuffer(index)!!
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        val encoding = outputFormat.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        require(encoding == AudioFormat.ENCODING_PCM_16BIT || encoding == AudioFormat.ENCODING_PCM_FLOAT) {
                            "Unsupported decoded audio format"
                        }
                        pcm.packet(buffer, outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                            outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT), encoding == AudioFormat.ENCODING_PCM_FLOAT)
                    }
                } finally {
                    decoder.releaseOutputBuffer(index, false)
                }
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                lastProgress = SystemClock.elapsedRealtime()
            }
        }
    }
}
