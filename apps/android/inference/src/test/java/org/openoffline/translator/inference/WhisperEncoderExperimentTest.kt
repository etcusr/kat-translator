package org.openoffline.translator.inference

import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.util.concurrent.CancellationException

class WhisperEncoderExperimentTest {
    @Test fun gateAllowsOnlyValidatedScope() {
        requireWhisperEncoderExperiment(KAI_TURBO_Q8_NAME,KAI_TURBO_Q8_BYTES,480000,false,true)
        for(frames in listOf(0,480001)) assertThrows(IllegalArgumentException::class.java) {
            requireWhisperEncoderExperiment(KAI_TURBO_Q8_NAME,KAI_TURBO_Q8_BYTES,frames,false,true)
        }
        assertThrows(IllegalArgumentException::class.java) {
            requireWhisperEncoderExperiment(KAI_TURBO_Q8_NAME,KAI_TURBO_Q8_BYTES,1,true,true)
        }
        assertThrows(IllegalArgumentException::class.java) {
            requireWhisperEncoderExperiment("wrong.bin",KAI_TURBO_Q8_BYTES,1,false,true)
        }
        assertThrows(IllegalArgumentException::class.java) {
            requireWhisperEncoderExperiment(KAI_TURBO_Q8_NAME,KAI_TURBO_Q8_BYTES-1,1,false,true)
        }
        assertThrows(IllegalStateException::class.java) {
            requireWhisperEncoderExperiment(KAI_TURBO_Q8_NAME,KAI_TURBO_Q8_BYTES,1,false,false)
        }
    }
    @Test fun digestIsRealAndCancellationIsPropagated() {
        val path=Files.createTempFile("encoder-gate", ".bin").toFile()
        try {
            path.writeText("abc")
            assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",whisperEncoderSha256(path){})
            assertThrows(CancellationException::class.java){whisperEncoderSha256(path){throw CancellationException()}}
            assertThrows(IllegalArgumentException::class.java){verifyWhisperEncoderModel(path){}}
        } finally { path.delete() }
    }
    @Test fun normalPolicyNeverSelectsExperimentAndOwnerIsFreedCorrectly() {
        assertEquals(WhisperBackend.I8MM,whisperBackendFor(KAI_TURBO_Q8_NAME,true,true))
        val freed=mutableListOf<Pair<WhisperBackend,Long>>()
        WhisperModelCache { b,h -> freed+=b to h }.use { cache ->
            cache.acquire("same",WhisperBackend.ARM82){1}
            cache.acquire("same",WhisperBackend.KAI_ARM82){2}
            assertEquals(2L,cache.acquire("same",WhisperBackend.KAI_ARM82){error("should reuse")})
            cache.acquire("same",WhisperBackend.ARM82){3}
            assertEquals(listOf(WhisperBackend.ARM82 to 1L,WhisperBackend.KAI_ARM82 to 2L),freed)
        }
        assertEquals(WhisperBackend.ARM82 to 3L,freed.last())
    }
}
