package org.openoffline.translator.android

import java.io.File
import java.io.IOException
import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ShareExportsTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun secondWindowCannotInvalidateAnOutstandingShare() {
        val exports = ShareExports(folder.root)
        val audio = exports.create("wav") { it.writeText("audio") }
        val image = exports.create("png") { it.writeText("picture") }
        val second = ShareExports(folder.root)
        val now = maxOf(audio.lastModified(), image.lastModified())
        second.prune(now + 59 * 60_000)
        assertEquals("audio", audio.readText())
        assertEquals("picture", image.readText())
        val old = folder.newFile("translation.png")
        val unrelated = folder.newFile("other.png")
        val nested = File(folder.root, "translation.wav").apply { mkdir() }
        second.prune(System.currentTimeMillis() + 61 * 60_000)
        assertFalse(audio.exists() || image.exists() || old.exists())
        assertTrue(unrelated.isFile && nested.isDirectory)
    }

    @Test fun failedOrCancelledExportsLeaveNoPartialFiles() {
        val exports = ShareExports(folder.root)
        for (error in listOf(IOException(), CancellationException())) {
            val result = runCatching { exports.create("png") { it.writeText("part"); throw error } }
            assertSame(error, result.exceptionOrNull())
        }
        assertThrows(IllegalStateException::class.java) { exports.create("wav") { it.createNewFile() } }
        assertTrue(folder.root.list()!!.isEmpty())
    }
}
