package org.openoffline.translator.android

import android.content.ContextWrapper
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class SpeechDetectorAssetTest {
    @Test fun interruptedFirstUseIsRepairedFromTheBundledModel() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = Files.createTempDirectory(app.cacheDir.toPath(), "detector").toFile()
        try {
            val context = object : ContextWrapper(app) {
                override fun getNoBackupFilesDir(): File = directory
            }
            val model = File(directory, "silero_vad.onnx")
            model.writeBytes(byteArrayOf(1, 2))
            val expected = app.assets.open(model.name).use { it.readBytes() }
            assertArrayEquals(expected, speechDetector(context).readBytes())
            assertEquals(model, speechDetector(context))
            assertEquals(listOf(model), directory.listFiles()!!.toList())
        } finally {
            directory.deleteRecursively()
        }
    }
}
