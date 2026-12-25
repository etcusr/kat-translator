package org.openoffline.translator.inference

import java.io.File
import java.security.MessageDigest

internal const val KAI_TURBO_Q8_NAME = "ggml-large-v3-turbo-q8_0.bin"
internal const val KAI_TURBO_Q8_BYTES = 874188075L
internal const val KAI_TURBO_Q8_SHA256 = "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1"

/** Explicit research route; rejection is visible to the caller, not an automatic fallback. */
internal fun requireWhisperEncoderExperiment(name:String,bytes:Long,frames:Int,repair:Boolean,available:Boolean) {
    require(name==KAI_TURBO_Q8_NAME && bytes==KAI_TURBO_Q8_BYTES) { "Encoder experiment requires verified large-v3-turbo Q8" }
    require(frames in 1..30*16000 && !repair) { "Encoder experiment supports recordings up to 30 seconds, without date/time repair" }
    check(available) { "Experimental ARM82 encoder library is unavailable on this device/build" }
}
internal fun whisperEncoderSha256(file:File,guard:()->Unit):String {
    val digest=MessageDigest.getInstance("SHA-256")
    file.inputStream().buffered(1024*1024).use { input ->
        val buffer=ByteArray(1024*1024)
        while(true) {
            guard()
            val n=input.read(buffer);if(n < 0)break
            digest.update(buffer,0,n)
        }
    }
    guard()
    return digest.digest().joinToString("") { "%02x".format(it) }
}
/** Check only while creating a new owned model handle, not on warm reuse. */
internal fun verifyWhisperEncoderModel(file:File,guard:()->Unit) {
    val modified=file.lastModified()
    require(file.isFile && file.name==KAI_TURBO_Q8_NAME && file.length()==KAI_TURBO_Q8_BYTES)
    check(whisperEncoderSha256(file,guard)==KAI_TURBO_Q8_SHA256 &&
        file.length()==KAI_TURBO_Q8_BYTES && file.lastModified()==modified) { "Experimental encoder model digest mismatch" }
}
