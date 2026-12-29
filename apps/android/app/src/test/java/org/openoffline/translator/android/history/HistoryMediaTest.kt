package org.openoffline.translator.android.history

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.CancellationException

class HistoryMediaTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun failedOrCancelledWriteKeepsThePreviousRecording() {
        val media = HistoryMedia(folder.root)
        val saved = folder.newFile("test.wav").apply { writeText("old") }
        assertThrows(IOException::class.java) {
            media.writeAudio("test.wav", { it.writeText("partial"); throw IOException() }, {})
        }
        assertEquals("old", saved.readText())
        assertThrows(CancellationException::class.java) {
            media.writeAudio("test.wav", { it.writeText("new") }, { throw CancellationException() })
        }
        assertEquals("old", saved.readText())
        assertEquals(listOf("test.wav"), folder.root.list()!!.toList())
        assertEquals("test.wav", media.writeAudio("test.wav", { it.writeText("new") }, {}))
        assertEquals("new", saved.readText())
        assertEquals("test.wav", media.attachment("test", saved.name, ".wav"))
    }

    @Test fun ignoreMissingUnrelatedOrLinkedAttachments() {
        val managed = folder.newFolder("managed")
        val media = HistoryMedia(managed)
        File(managed,"one.wav").writeText("one")
        val external = folder.newFile("external.wav")
        Files.createSymbolicLink(File(managed,"two.wav").toPath(),external.toPath())
        assertNull(media.attachment("two", "one.wav", ".wav"))
        assertNull(media.attachment("two", "two.wav", ".wav"))
        assertNull(media.attachment("three","three.png",".png"))
        assertNull(media.file("../external.wav"))
        assertNull(media.file("data.json"))
        assertThrows(IllegalArgumentException::class.java) {
            media.writeAudio("../external.wav", { fail("Unexpected write") }, {})
        }
        assertTrue(external.exists())
    }
}
