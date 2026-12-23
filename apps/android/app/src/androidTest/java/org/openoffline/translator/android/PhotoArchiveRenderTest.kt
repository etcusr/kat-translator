package org.openoffline.translator.android

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.openoffline.translator.inference.OcrBlock
import java.io.File

class PhotoArchiveRenderTest {
    @Test fun disabledDoesNotRenderAndEnabledWritesAndReleasesExactPixels() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(Build.HARDWARE=="ranchu" && inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticHistory")=="1")
        val dir=File(inst.targetContext.cacheDir,"archive-render-${SystemClock.elapsedRealtimeNanos()}")
        assertTrue(dir.mkdir())
        val source=Bitmap.createBitmap(1800,2000,Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        val blocks=(0 until 64).map { i ->
            val x=.035f+(i/32)*.49f;val y=.03f+(i%32)*.029f
            OcrBlock("Room $i",x,y,x+.43f,y+.022f)
        }
        val translations=(0 until 64).map { i ->
            listOf("Перевод записи номер","Đọc hướng dẫn trước khi sử dụng","朝食は午前七時からです","رقم الحجز")[i%4]+" ${i+101}"
        }
        val times=mutableListOf<Double>()
        var bytes=0
        var renders=0
        var destinations=0
        var generated:Bitmap?=null
        val render={
            val start=SystemClock.elapsedRealtimeNanos()
            val output=renderPhoto(source,blocks,translations)
            times+=(SystemClock.elapsedRealtimeNanos()-start)/1_000_000.0
            bytes=output.allocationByteCount
            renders++
            generated=output
            output
        }
        val file=File(dir,"translated.png")
        val dest={ destinations++;file }
        try {
            repeat(4) { assertNull(writePhotoArchive(false,render,dest)) }
            assertEquals(0,renders);assertEquals(0,destinations)
            assertFalse(file.exists())
            repeat(4) {
                assertEquals(file.name,writePhotoArchive(true,render,dest))
                assertTrue(requireNotNull(generated).isRecycled)
            }
            assertEquals(4,renders);assertEquals(4,destinations)
            val actual=requireNotNull(BitmapFactory.decodeFile(file.path))
            val expected=renderPhoto(source,blocks,translations)
            try {
                assertTrue(expected.sameAs(actual))
                assertFalse(source.isRecycled)
                assertEquals(Color.WHITE,source.getPixel(0,0))
            } finally { actual.recycle();expected.recycle() }
            val blocked=File(dir,"not-a-file").apply { assertTrue(mkdir()) }
            assertThrows(Exception::class.java) { writePhotoArchive(true,render) { blocked } }
            assertTrue(requireNotNull(generated).isRecycled)
            assertTrue(blocked.isDirectory)
            inst.sendStatus(0,Bundle().apply { putString("stream",
                "\nPHOTO_ARCHIVE_LAZY_PASS disabled=0 renders enabled=4 copiedBytes=$bytes renderMs=$times exactPNG=true recycled=true\n") })
        } finally { source.recycle();dir.deleteRecursively() }
    }
}
