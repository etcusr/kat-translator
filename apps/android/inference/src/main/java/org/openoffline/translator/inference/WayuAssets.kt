package org.openoffline.translator.inference

import android.content.Context
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipInputStream

/** Installs code shipped inside the signed APK, never code from downloaded voice packages. */
object WayuAssets {
    // All callers share the embedded mutable frontend, and its GIL can be
    // released inside Python. Keep one process-local lock across native calls.
    private val frontendLock=Any()
    internal fun <T> withFrontend(block:()->T):T = synchronized(frontendLock,block)
    @Synchronized fun prepare(context:Context):String {
        val digest=context.assets.open("wayu-runtime.sha256").bufferedReader().use{it.readText().trim()}
        require(digest.matches(Regex("[0-9a-f]{64}")))
        val target=File(context.noBackupFilesDir,"wayu-runtime-${digest.take(16)}")
        if(File(target,".complete").readTextOrNull()==digest)return target.absolutePath
        val temporary=File(context.noBackupFilesDir,"wayu-runtime-${digest.take(16)}.partial")
        if(temporary.exists())check(temporary.deleteRecursively())
        check(temporary.mkdirs())
        val archive=File(temporary,"runtime.zip")
        try {
            val actual=MessageDigest.getInstance("SHA-256")
            context.assets.open("wayu-runtime.zip").use{input->archive.outputStream().use{output->
                val buffer=ByteArray(65536);var size=0L
                while(true){val n=input.read(buffer);if(n<0)break;size+=n;require(size<=64L*1024*1024);actual.update(buffer,0,n);output.write(buffer,0,n)}
            }}
            check(actual.digest().joinToString(""){"%02x".format(it)}==digest){"Wayu runtime asset digest mismatch"}
            var total=0L;var count=0
            ZipInputStream(archive.inputStream().buffered()).use{zip->
                while(true){val entry=zip.nextEntry?:break;require(++count<=5000)
                    val name=entry.name;require(!name.startsWith('/') && !name.contains('\\') && name.split('/').none{it==".."||it=="."})
                    val output=File(temporary,name);require(output.canonicalPath.startsWith(temporary.canonicalPath+File.separator))
                    if(entry.isDirectory){check(output.mkdirs()||output.isDirectory);continue}
                    check(output.parentFile!!.mkdirs()||output.parentFile!!.isDirectory);check(!output.exists())
                    output.outputStream().use{stream->val buffer=ByteArray(65536);while(true){val n=zip.read(buffer);if(n<0)break;total+=n;require(total<=160L*1024*1024);stream.write(buffer,0,n)}}
                    check(output.setReadOnly())
                }
            }
            check(archive.delete());File(temporary,".complete").writeText(digest)
            if(target.exists())check(target.deleteRecursively())
            check(temporary.renameTo(target)){"Cannot install Wayu runtime"}
            return target.absolutePath
        }catch(t:Throwable){temporary.deleteRecursively();throw t}
    }
    /** Diagnostic/frontend API, identical phoneme IDs to the shared Apple implementation. */
    fun tokens(context:Context,text:String):LongArray {
        require(text.isNotBlank() && text.length<=2000 && '\u0000' !in text)
        val root=prepare(context)
        return withFrontend { MediaNative.wayuTokens(root.toByteArray(Charsets.UTF_8),text.toByteArray(Charsets.UTF_8)) }
    }
    /** Exact inverse of the pinned Wayu vocabulary; tokens() already calls
     * the same phonemes() frontend as Apple and wraps its output with zero pads.
     * Decode the verified shipped config, never guess or load voice weights. */
    fun phonemes(context:Context,text:String):String? {
        require(text.isNotBlank() && text.length<=2000 && '\u0000' !in text)
        val root=prepare(context)
        val ids=withFrontend { MediaNative.wayuTokens(root.toByteArray(Charsets.UTF_8),text.toByteArray(Charsets.UTF_8)) }
        if(ids.size !in 3..502 || ids.first()!=0L || ids.last()!=0L)return null
        val vocab=phoneticVocabulary(root)
        return buildString {
            for(i in 1 until ids.lastIndex) append(vocab[ids[i]] ?: return null)
        }.takeIf(String::isNotBlank)
    }

    private var phoneticCache:Pair<String,Map<Long,String>>?=null
    @Synchronized private fun phoneticVocabulary(root:String):Map<Long,String> {
        phoneticCache?.takeIf { it.first==root }?.let { return it.second }
        // prepare() validates and atomically installs the signed APK asset.
        val configFile=File(root,"WayuPython/assets/kokoro_config.json")
        require(configFile.length() in 1..65536L)
        val config=org.json.JSONObject(configFile.readText())
        val vocab=config.getJSONObject("vocab")
        val n=config.getInt("n_token")
        require(n in 1..4096 && vocab.length() in 1..4096)
        val reverse=HashMap<Long,String>()
        var hasLow=false
        for(symbol in vocab.keys()) {
            require(symbol.codePointCount(0,symbol.length)==1)
            val id=vocab.getLong(symbol)
            require(id in 1..4095 && reverse.put(id,symbol)==null)
            if(symbol=="˩")hasLow=true
        }
        // Matches get_thai_vocab() in the bundled kokoro_thai/vocab.py:
        // the Thai LOW tone uses the first nonzero free embedding row.
        if(!hasLow) {
            val free=(1L until n.toLong()).firstOrNull { it !in reverse } ?: error("No Thai low-tone token")
            reverse[free]="˩"
        }
        return reverse.toMap().also { phoneticCache=root to it }
    }
    private fun File.readTextOrNull():String?=if(isFile)readText() else null
}
