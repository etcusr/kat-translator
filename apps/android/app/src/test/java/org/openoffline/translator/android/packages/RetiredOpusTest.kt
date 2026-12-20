package org.openoffline.translator.android.packages

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files

class RetiredOpusTest {
    @Test fun cleanupHandlesAllFormerPackagesWithoutTouchingOtherDownloads() {
        val root = Files.createTempDirectory("kat-packages").toFile()
        try {
            val packages = File(root, "packages")
            assertEquals(56, RetiredOpus.ids.size)
            assertTrue("opus-tc-big-en-cat-oci-spa-int8" in RetiredOpus.ids)
            val removed = RetiredOpus.ids.flatMap {
                listOf("$it/en-ru/model.bin", "$it.receipt.json", "$it.receipt.json.tmp", ".backup-$it/old",
                    ".downloads/$it/part.partial", ".downloads/$it/import.partial", ".staging/$it/model.bin")
            }
            val kept = listOf("voxnexus-mt-06b-q4-0.bin", "whisper/model.bin", "mms-tts-ban-onnx/voice.bin",
                ".downloads/index-translate-9b-q4km/part.partial", ".staging/opus-test/metadata",
                "opus-mt-tiny-en-ru-int8-local/file", "opus-mt-big-en-zle-int8.receipt.json.backup",
                "opus-tc-big-unknown-int8/data", ".lock")
            for (path in removed + kept) File(packages, path).apply { parentFile!!.mkdirs(); writeText(path) }
            val originals = listOf("Kat-OPUS-Tiny-RU-EN.tar.bz2", "record.opus", "history.json", "Index.gguf")
            for (path in originals) File(root, path).writeText(path)
            repeat(2) { assertTrue(RetiredOpus.removeFrom(packages)) }
            for (path in removed) assertFalse(path, File(packages, path).exists())
            for (path in kept) assertEquals(path, File(packages, path).readText())
            for (path in originals) assertEquals(path, File(root, path).readText())
        } finally { root.deleteRecursively() }
    }

    @Test fun cleanupDoesNotFollowLinksToOtherFolders() {
        val root = Files.createTempDirectory("kat-links")
        val packages = Files.createDirectory(root.resolve("packages"))
        val other = Files.createDirectory(root.resolve("user"))
        val id = "opus-mt-tiny-en-ru-int8"
        val file = Files.write(other.resolve(id), byteArrayOf(42))
        val downloadLink = Files.createSymbolicLink(packages.resolve(".downloads"), other)
        val nestedLink = Files.createSymbolicLink(Files.createDirectory(packages.resolve(id)).resolve("nested"), other)
        try {
            assertTrue(RetiredOpus.removeFrom(packages.toFile()))
            assertTrue(Files.isSymbolicLink(downloadLink))
            assertArrayEquals(byteArrayOf(42), Files.readAllBytes(file))
        } finally {
            Files.deleteIfExists(downloadLink)
            Files.deleteIfExists(nestedLink)
            root.toFile().deleteRecursively()
        }
    }
}
