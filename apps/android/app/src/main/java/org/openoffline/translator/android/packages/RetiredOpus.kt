package org.openoffline.translator.android.packages

import java.io.File
import java.io.IOException
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.SimpleFileVisitor
import java.nio.file.attribute.BasicFileAttributes

/** Exact names in the old Android package catalog. Imported originals live outside this store. */
internal object RetiredOpus {
    private val routes = """
        zle-de de-zle zle-fr fr-zle zle-es es-zle zle-it it-zle zle-pt pt-zle zle-fi fi-zle
        zle-zle zle-zlw zlw-zle zle-zls zls-zle zle-gmq gmq-zle en-es en-fr en-it en-bg en-el
        en-et en-hu en-lt en-lv en-ro en-tr en-pt en-ar en-fi en-gmq en-ces_slk en-cat_oci_spa
        fr-en it-en ar-en bg-en el-en et-en fi-en hu-en lt-en lv-en tr-en he-en cat_oci_spa-en
        ces_slk-en zlw-en sh-en zls-en gmq-en
    """.trimIndent().split(Regex("\\s+"))

    val ids = routes.map { "opus-tc-big-" + it.replace('_', '-') + "-int8" }.toSet() +
        setOf("opus-mt-tiny-en-ru-int8", "opus-mt-big-en-zle-int8")
    private val names = ids.flatMap { listOf(it, ".backup-$it", "$it.receipt.json", "$it.receipt.json.tmp") }.toSet()

    /** Called under PackageRepository's exclusive storage lock. A failed deletion is retried
     * on the next restore. Never traverse linked folders or prevent loading active models. */
    fun removeFrom(packages: File): Boolean = try {
        removeKnownFiles(packages)
    } catch (_: SecurityException) {
        false
    }

    private fun removeKnownFiles(packages: File): Boolean {
        if (!Files.isDirectory(packages.toPath(), NOFOLLOW_LINKS)) return false
        var complete = true
        for (dir in listOf(packages, File(packages, ".downloads"), File(packages, ".staging"))) {
            if (!Files.isDirectory(dir.toPath(), NOFOLLOW_LINKS)) continue
            val allowed = if (dir == packages) names else ids
            val files = dir.listFiles()
            if (files == null) {
                complete = false
                continue
            }
            for (file in files) {
                if (file.name !in allowed) continue
                try {
                    // walkFileTree does not follow symbolic links, including inside the package.
                    Files.walkFileTree(file.toPath(), object : SimpleFileVisitor<Path>() {
                        override fun visitFile(path: Path, attrs: BasicFileAttributes): FileVisitResult {
                            Files.deleteIfExists(path)
                            return FileVisitResult.CONTINUE
                        }
                        override fun postVisitDirectory(path: Path, error: IOException?): FileVisitResult {
                            if (error != null) throw error
                            Files.deleteIfExists(path)
                            return FileVisitResult.CONTINUE
                        }
                    })
                } catch (_: IOException) {
                    complete = false
                }
            }
        }
        return complete
    }
}
