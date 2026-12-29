package org.openoffline.translator.android

import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SpeechDetectorCacheTest {
    @get:Rule val folder = TemporaryFolder()
    private val cache = SpeechDetectorCache()
    private val model = byteArrayOf(1, 2, 3, 4)

    @Test fun replacesTruncatedAndObsoleteFilesAndRecoversAfterDeletion() {
        val file = folder.newFile("vad")
        File(folder.root, "vad.part").writeBytes(byteArrayOf(1))
        file.writeBytes(byteArrayOf(1, 2))
        assertArrayEquals(model, cache.prepare(file) { model }.readBytes())
        assertFalse(File(folder.root, "vad.part").exists())
        cache.prepare(file) { error("Repeated read") }
        file.writeBytes(byteArrayOf(1))
        assertArrayEquals(model, cache.prepare(file) { model }.readBytes())
        assertTrue(file.delete())
        assertArrayEquals(model, cache.prepare(file) { model }.readBytes())
        val update = model.reversedArray()
        assertArrayEquals(update, SpeechDetectorCache().prepare(file) { update }.readBytes())
    }

    @Test fun failedCopyKeepsPreviousFileAndAllowsRetry() {
        val file = folder.newFile("vad")
        file.writeBytes(model)
        folder.newFolder("vad.part")
        assertThrows(IOException::class.java) { cache.prepare(file) { model.reversedArray() } }
        assertArrayEquals(model, file.readBytes())
        assertArrayEquals(model.reversedArray(), cache.prepare(file) { model.reversedArray() }.readBytes())
    }

    @Test fun parallelUsersShareOneCompleteCopy() {
        val file = File(folder.root, "vad")
        val reads = AtomicInteger()
        val pool = Executors.newFixedThreadPool(3)
        try {
            val tasks = List(12) {
                pool.submit<ByteArray> { cache.prepare(file) { reads.incrementAndGet(); model }.readBytes() }
            }
            tasks.forEach { assertArrayEquals(model, it.get()) }
            assertEquals(1, reads.get())
        } finally { pool.shutdownNow() }
    }
}
