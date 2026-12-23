package org.openoffline.translator.android

import android.os.Bundle
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.PackageCatalog
import org.openoffline.translator.android.packages.PackageRepository
import org.openoffline.translator.inference.IndexEngine
import org.openoffline.translator.inference.IndexRequest
import org.openoffline.translator.inference.TranslationResult
import java.io.File

/** Opt-in: translates "id|text" lines from a file in the app cache with the installed Index model.
 * Arguments: file, target (default en), model (9b), or gguf (absolute path of a research model, not a package)
 * with template (index/gemma) and source; mtp=true uses the Android MTP driver (9B GGUF with a nextn layer). Prints results only; no content assertion. */
@RunWith(AndroidJUnit4::class)
class IndexTranslateProbe {
    @get:Rule val environment=UiTestEnvironment.wrap()
    private val inst get()=InstrumentationRegistry.getInstrumentation()

    @Test(timeout=900000) fun translate() {
        val args=InstrumentationRegistry.getArguments()
        val name=args.getString("file");assumeTrue("file argument required",name!=null)
        val target=args.getString("target") ?: "en"
        require(args.getString("model","9b")=="9b")
        val id=PackageCatalog.INDEX_ID
        val context=inst.targetContext
        val store=PackageRepository(context)
        // Receipts are verified asynchronously after the repository starts.
        val deadline=SystemClock.elapsedRealtime()+180_000
        var installed=store.installedPath(id)
        while(installed==null && SystemClock.elapsedRealtime()<deadline) { Thread.sleep(100);installed=store.installedPath(id) }
        val gguf=args.getString("gguf")
        val path=if(gguf!=null)File(gguf) else checkNotNull(installed) { "$id is not installed" }
        val template=args.getString("template") ?: "index"
        val source=args.getString("source") ?: "ru"
        val names=mapOf("ru" to "Russian","en" to "English")
        val lines=File(context.cacheDir,name!!).readLines().filter { it.contains('|') }
        (if(gguf==null)store.acquire(id) else AutoCloseable {}).use {
            IndexEngine.open(path.path,gpu=true,flash=true,mtp=args.getString("mtp")=="true").use { engine ->
                for(line in lines) {
                    val (key,text)=line.split('|',limit=2)
                    val begin=SystemClock.elapsedRealtimeNanos()
                    val result=if(template=="gemma") {
                        // TranslateGemma model-card prompt.
                        val from=names.getValue(source);val to=names.getValue(target)
                        engine.translatePrompt("<bos><start_of_turn>user\nYou are a professional $from ($source) to $to ($target) translator. Your goal is to accurately convey the meaning and nuances of the original $from text while adhering to $to grammar, vocabulary, and cultural sensitivities.\nProduce only the $to translation, without any additional explanations or commentary. Please translate the following $from text into $to:\n\n\n",
                            text,"<end_of_turn>\n<start_of_turn>model\n")
                    } else engine.translate(IndexRequest(text,target))
                    val output=(result as? TranslationResult.Success)?.text ?: result.toString()
                    val row=JSONObject().put("id",key).put("accepted",(result as? TranslationResult.Success)?.acceptedTokens ?: 0).put("drafted",(result as? TranslationResult.Success)?.draftedTokens ?: 0).put("seconds",(SystemClock.elapsedRealtimeNanos()-begin)/1e9).put("text",output)
                    inst.sendStatus(0,Bundle().apply { putString("stream","\nINDEX_PROBE $row\n") })
                }
            }
        }
    }
}
