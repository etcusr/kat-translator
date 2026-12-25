package org.openoffline.translator.inference

import java.io.File
import java.security.MessageDigest
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.BasicFileAttributes

/** Optional verified preview assets. The provided language is manual, not a detected label. */
object FluidSpeechExperiment {
    const val id = "fluid-speech-pro-accuracy4-experimental"
    const val runtime = "fluid-speech-pro-accuracy4"
    const val maxFrames = 30*16000
    const val sourceUrl = "https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-onnx/tree/fa588e9f87f1b9ad0ca2e2d8f7eaf84dc3803581"
    val languages = "bg hr cs da nl en et fi fr de el hu it lv lt mt pl pt ro sk sl es sv ru uk".split(" ").toSet()
    data class Asset(val name:String,val bytes:Long,val sha256:String)
    val files = listOf(
        Asset("NOTICE.txt",494L,"8786bc4857cd7194d8914d1c9514229cedf6e05d5564978d3b596b001a36444e"),
        Asset("config.json",98L,"21565538716b1cb134a096e3df9fa3f27f0470bc09c596d9faa578dc27d945d5"),
        Asset("decoder.accuracy4.int8.onnx",4797L,"0bd3e225124a8a90373e500f62516270fd85fdf42237aa569489b232d21cac08"),
        Asset("decoder.int8.onnx.data",47251456L,"632c3cbf59d3e52d2f7f4dda3bf8e28c045f7a3bb3dbef0f44529ba63926efaa"),
        Asset("encoder-model.accuracy4.int8.onnx",961733L,"4d8be755db6226acd73c62d2bcc29d35fe6789ad9d048c0b86fbca1e10c58d58"),
        Asset("encoder-model.int8.onnx.data",745971712L,"d2f8bfbb1fa399f207cde85aa3fabee0d67f6730cb31cbf31832c10de69f9c3c"),
        Asset("joiner.accuracy4.int8.onnx",2823L,"8a165011b50db5ade3b5b7ba31a8005910b339b102cc8513732e9d0d967f22c5"),
        Asset("joiner.int8.onnx.data",6564352L,"7473427ab99417fae8cf7025ba11507cb5dcc223194bae2f79064dde0936d0af"),
        Asset("vocab.txt",93939L,"d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"),
    )
    fun requireRequest(language:String,frames:Int) {
        require(language in languages) { "Select one of the 25 supported languages manually; Auto is not supported" }
        require(frames in 1..maxFrames) { "Fluid experimental recognition supports recordings up to 30 seconds; select Whisper for longer audio" }
    }
    /** The publisher emits a literal unknown-token sentinel. Preserve it; never feed it to translation. */
    fun hasUnknownToken(text:String):Boolean = text.contains("<unk>")
    /** A wholly Latin-script result for explicitly selected RU/UK is uncertain (e.g. noisy Нет -> Yeah).
     * This is not language detection: mixed-script names and numeric-only utterances are allowed. */
    fun wrongScript(language:String,text:String):Boolean = language in setOf("ru","uk") &&
        text.any { it.isLetter() && Character.UnicodeScript.of(it.code)==Character.UnicodeScript.LATIN } &&
        text.none { it.isLetter() && Character.UnicodeScript.of(it.code)==Character.UnicodeScript.CYRILLIC }
    fun requiresReview(language:String,text:String):Boolean = hasUnknownToken(text) || wrongScript(language,text)
    private fun sha256(file:File,guard:()->Unit):String {
        val digest=MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered(1024*1024).use { input ->
            val buffer=ByteArray(1024*1024)
            while(true) { guard();val n=input.read(buffer);if(n<0)break;digest.update(buffer,0,n) }
        }
        guard()
        return digest.digest().joinToString("") { "%02x".format(it) }
    }
    private fun stamp(root:File,asset:Asset):String {
        val f=File(root,asset.name)
        val a=Files.readAttributes(f.toPath(),BasicFileAttributes::class.java,LinkOption.NOFOLLOW_LINKS)
        check(f.canonicalFile==f.absoluteFile && a.isRegularFile && a.size()==asset.bytes) { "Invalid Fluid Speech asset: ${asset.name}" }
        return "${f.path}:${a.size()}:${a.lastModifiedTime()}:${a.fileKey()}"
    }
    internal fun identity(directory:File):String {
        val root=directory.canonicalFile
        check(root.isDirectory) { "Import the verified Fluid Speech package first" }
        return files.joinToString("|") { stamp(root,it) }
    }
    internal fun verifyDirectory(directory:File,guard:()->Unit):String {
        val root=directory.canonicalFile
        val before=identity(root)
        for(asset in files) {
            guard();val f=File(root,asset.name)
            check(sha256(f,guard)==asset.sha256) { "Invalid Fluid Speech asset digest: ${asset.name}" }
        }
        guard()
        return identity(root).also { check(it==before) { "Fluid Speech package changed during verification" } }
    }
}
