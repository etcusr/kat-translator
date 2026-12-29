package org.openoffline.translator.android

import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Test

class SharedImageImportTest {
    @Test fun decoderSeesOnlySuppliedBytesEvenAcrossBufferGrowth() {
        val bytes=ByteArray(65537) { (it % 239).toByte() }
        val input=readImageBytes(bytes.inputStream(),bytes.size) {}
        assertEquals(0,input.position())
        assertEquals(bytes.size,input.capacity())
        assertEquals(bytes.size,input.remaining())
        assertArrayEquals(bytes,ByteArray(bytes.size).also { input.get(it) })
    }

    @Test fun oversizedEmptyAndStalledInputsAreRejected() {
        assertThrows(IOException::class.java) { readImageBytes(ByteArray(65537).inputStream(),65536) {} }
        assertThrows(IOException::class.java) { readImageBytes(ByteArray(0).inputStream(),1024) {} }
        val stalled=object:InputStream() {
            override fun read() = -1
            override fun read(b:ByteArray,off:Int,len:Int) = 0
        }
        assertThrows(IOException::class.java) { readImageBytes(stalled,1024) {} }
    }

    @Test fun cancellationDoesNotReturnAPartialImage() {
        val input=ByteArray(65537).inputStream()
        var checked=0
        assertThrows(CancellationException::class.java) {
            readImageBytes(input,65537) { if(++checked==2)throw CancellationException() }
        }
        assertEquals(1,input.available())
    }
}
