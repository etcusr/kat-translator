@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package org.openoffline.translator.android

import android.content.Context
import android.icu.text.BreakIterator
import android.icu.text.Transliterator
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.openoffline.translator.inference.WayuAssets
import java.text.Normalizer
import java.util.Locale
import java.util.UUID

/** Pages retain the original text; the grapheme limit never splits a Thai
 * combining mark or surrogate pair, and prefers a word boundary near the end. */
internal fun pronunciationPages(original:String, language:String):List<String> {
    if(original.isBlank()) return emptyList()
    val characters=BreakIterator.getCharacterInstance(Locale.ROOT).also { it.setText(original) }
    val words=BreakIterator.getWordInstance(Locale.forLanguageTag(language)).also { it.setText(original) }
    val maximum=if(language=="th")120 else 420
    var start=0
    val result=ArrayList<String>()
    while (start < original.length) {
        var end=start
        var near=start
        // Seek once after a word-boundary rewind, then scan sequentially.
        for(index in 0 until maximum) {
            if(end==original.length) break
            val next=if(index==0)characters.following(start) else characters.next()
            if(next==BreakIterator.DONE) break
            end=next
            if(index==maximum*4/7-1) near=end
        }
        if(end < original.length) {
            val boundary=if(words.isBoundary(end))end else words.preceding(end)
            if(boundary > near && characters.isBoundary(boundary)) end=boundary
        }
        check(end > start)
        val part=original.substring(start,end)
        if(part.isNotBlank()) result.add(part)
        start=end
    }
    return result
}

internal fun pronunciationWords(text:String,language:String):List<IntRange> {
    val iterator=BreakIterator.getWordInstance(Locale.forLanguageTag(language)).also { it.setText(text) }
    val result=ArrayList<IntRange>()
    var start=iterator.first()
    var end=iterator.next()
    while(end!=BreakIterator.DONE) {
        var offset=start
        while(offset<end) {
            val point=text.codePointAt(offset)
            if(Character.isLetterOrDigit(point)) {
                result.add(start until end)
                break
            }
            offset+=Character.charCount(point)
        }
        start=end
        end=iterator.next()
    }
    return result
}

internal data class PronunciationHint(val latin:String?=null,val cyrillic:String?=null,val unknown:Boolean=false,val thaiTones:Boolean=false)

internal object PracticeGuide {
    private var dictionary:EnglishPronunciation?=null
    @Synchronized private fun english(context:Context):EnglishPronunciation {
        dictionary?.let { return it }
        return context.assets.open("EnglishPronunciation.tsv").use { EnglishPronunciation(it.readBytes()) }.also { dictionary=it }
    }
    fun reading(context:Context,text:String,language:String):PronunciationHint = when(language) {
        "en" -> english(context).reading(text.trim()).let { PronunciationHint(it.ipa.takeIf { _ -> it.cyrillic!=null },it.cyrillic,it.unknown) }
        "th" -> WayuAssets.phonemes(context,text)?.let(::thai) ?: PronunciationHint()
        "vi" -> text.trim().let { PronunciationHint(it,approximate(it,"vi")) }
        "zh" -> {
            // Restrict Han-Latin to Chinese; it would give Mandarin readings for Japanese kanji.
            val pinyin=Transliterator.getInstance("Han-Latin").transliterate(text).trim()
            if(pinyin==text.trim() || pinyin.codePoints().anyMatch { Character.UnicodeScript.of(it)==Character.UnicodeScript.HAN }) PronunciationHint()
            else PronunciationHint(pinyin,approximate(pinyin,"zh"))
        }
        else -> PronunciationHint()
    }
    // Same Kokoro token-to-tone mapping used by the shared Apple frontend.
    internal fun thai(phonemes:String):PronunciationHint {
        val tones=mapOf('→' to "→",'˩' to "˩",'↘' to "↘",'↗' to "˥",'↓' to "↗")
        val symbols=mapOf('ʰ' to "h",'t' to "t",'ɕ' to "ch",'ɛ' to "ae",'ɔ' to "o",'ɯ' to "ue",
            'ɤ' to "oe",'ŋ' to "ng",'ʔ' to "’",'ɡ' to "g",'j' to "y",'ː' to ":")
        var boundary=false
        val latin=buildString {
            for(c in phonemes.replace("tɕʰ","ch").replace("tɕ","ch")) {
                if(boundary && c.isLetter()) append(' ')
                append(tones[c] ?: symbols[c] ?: c.toString())
                boundary=c in tones
            }
        }.trim()
        return PronunciationHint(latin,approximate(latin,"th"),thaiTones=phonemes.any { it in tones })
    }

    /** Same deliberately approximate reading as the Apple language guides.
     * Vietnamese retains vowel quality (ơ, ư, ê); the original spelling is shown
     * alongside the Cyrillic hint because the latter omits lexical tones. */
    private fun approximate(input:String,language:String):String? {
        val normalized=Normalizer.normalize(input.lowercase(Locale.ROOT),Normalizer.Form.NFD)
        val plain=if(language=="vi") normalized.filterNot { it in "\u0300\u0301\u0303\u0309\u0323" }
            else normalized.filterNot { Character.getType(it)==Character.NON_SPACING_MARK.toInt() }
        var letters=Normalizer.normalize(plain,Normalizer.Form.NFC)
        val groups=when(language) {
            "vi" -> listOf("ngh" to "нг","ng" to "нг","nh" to "нь","ch" to "ч","tr" to "ч",
                "ph" to "ф","th" to "т","kh" to "х","gh" to "г","gi" to "з","qu" to "ку","đ" to "д",
                "d" to "з","x" to "с","c" to "к","ơ" to "о","ư" to "ы","ê" to "э","ô" to "о","ă" to "а","â" to "а","y" to "и")
            "zh" -> listOf("zh" to "чж","ch" to "ч","sh" to "ш","ng" to "н","jie" to "цзе","xie" to "се",
                "q" to "ц","x" to "с","j" to "цз","c" to "ц","z" to "цз","r" to "ж")
            else -> listOf("ph" to "пх","kh" to "кх","th" to "тх","ch" to "ч","ng" to "нг","ae" to "э","ue" to "ы","oe" to "ё","y" to "й")
        }
        for((from,to) in groups) letters=letters.replace(from,to)
        val table=mapOf('a' to "а",'b' to "б",'c' to "к",'d' to "д",'e' to "е",'f' to "ф",'g' to "г",'h' to "х",'i' to "и",'j' to "дж",'k' to "к",'l' to "л",'m' to "м",'n' to "н",'o' to "о",'p' to "п",'q' to "к",'r' to "р",'s' to "с",'t' to "т",'u' to "у",'v' to "в",'w' to "у",'x' to "кс",'y' to "й",'z' to "з",'æ' to "э",'œ' to "ё",'ø' to "о",'ŋ' to "нг",'ə' to "э",'ß' to "с",'ł' to "л")
        return buildString(letters.length) {
            for(letter in letters) {
                val mapped=table[letter]
                if(mapped==null)append(letter) else append(mapped)
            }
        }.takeIf { it.isNotBlank() && it!=input }

    }
}

/** The engine contract distinguishes installed offline voices from network-only
 * or not-yet-downloaded voices. Never invoke a fallback language or network voice. */
internal fun practiceVoice(voices:Set<Voice>,language:String,preferred:Voice?):Voice? {
    val requested=Locale.forLanguageTag(if(language=="zh")"zh-CN" else language)
    // The catalog distinguishes these default writing systems from explicit alternatives
    // such as sr-Latn and uz-Cyrl. A system default for the other script is not suitable.
    val defaultScript=when(language) {
        "sr" -> "Cyrl"
        "uz" -> "Latn"
        "hi" -> "Deva"
        "ur" -> "Arab"
        "zh" -> "Hans"
        else -> null
    }
    val candidates=voices.filter { v ->
        !v.isNetworkConnectionRequired &&
            TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in v.features.orEmpty() &&
            v.locale.language==requested.language &&
            (requested.script.isEmpty() || v.locale.script==requested.script) &&
            (defaultScript==null || v.locale.script.isEmpty() || v.locale.script==defaultScript) &&
            (language!="zh" || v.locale.country in setOf("","CN","SG"))
    }
    return candidates.firstOrNull { it==preferred }
        ?: candidates.sortedWith(compareByDescending<Voice> { it.locale==requested }.thenByDescending { it.quality }.thenBy { it.name }).firstOrNull()
}

/** Separate speech session, no translation/history/export state. Main-thread
 * callbacks are guarded by a unique utterance ID and the lifecycle. */
private class PracticeSpeaker(private val context:Context,private val language:String) {
    private val handler=Handler(Looper.getMainLooper())
    private var engine:TextToSpeech?=null
    private var selected:Voice?=null
    private var active:String?=null
    private var closed=false
    var loading by mutableStateOf(true); private set
    var available by mutableStateOf(false); private set
    var playing by mutableStateOf(false); private set

    fun initialize() {
        if(closed)return
        try {
            engine=TextToSpeech(context) { status -> handler.post {
                if(closed)return@post
                loading=false
                if(status!=TextToSpeech.SUCCESS)return@post
                val speech=engine ?: return@post
                val candidate=runCatching { practiceVoice(speech.voices.orEmpty(),language,speech.defaultVoice) }.getOrNull()
                if(candidate==null)return@post
                available=runCatching {
                    if(speech.setVoice(candidate)!=TextToSpeech.SUCCESS || speech.voice!=candidate) return@runCatching false
                    selected=candidate
                    if(speech.setSpeechRate(.72f)!=TextToSpeech.SUCCESS) return@runCatching false
                    speech.setOnUtteranceProgressListener(object:UtteranceProgressListener() {
                        override fun onStart(id:String?) {}
                        override fun onDone(id:String?) { finished(id) }
                        @Deprecated("Deprecated in Android") override fun onError(id:String?) { finished(id) }
                        override fun onError(id:String?,errorCode:Int) { finished(id) }
                        override fun onStop(id:String?,interrupted:Boolean) { finished(id) }
                    })==TextToSpeech.SUCCESS
                }.getOrDefault(false)
            } }
        } catch(_:Exception){ loading=false }
    }
    private fun finished(id:String?) { handler.post { if(!closed && id!=null && active==id) { active=null;playing=false } } }
    fun read(original:String) {
        val speech=engine ?: return
        val voice=selected ?: return
        if(closed || !available || original.isBlank())return
        // Reconfirm the selected voice before every request; some engines can
        // change their default when a voice package disappears.
        if(runCatching { practiceVoice(speech.voices.orEmpty(),language,voice)==voice &&
                speech.setVoice(voice)==TextToSpeech.SUCCESS && speech.voice==voice }.getOrDefault(false).not()) {
            stop(); available=false; return
        }
        stop()
        val id=UUID.randomUUID().toString()
        active=id
        playing=runCatching { speech.speak(original,TextToSpeech.QUEUE_FLUSH,null,id)==TextToSpeech.SUCCESS }.getOrDefault(false)
        if(!playing) active=null
    }
    fun stop() { active=null;playing=false;runCatching { engine?.stop() } }
    fun close() { closed=true;stop();runCatching { engine?.shutdown() };engine=null;selected=null }
}

@Composable internal fun PronunciationAction(action:()->Unit) {
    TextButton(onClick=action,modifier=Modifier.heightIn(min=44.dp).testTag("translation.pronunciation"),
        contentPadding=PaddingValues(horizontal=0.dp,vertical=8.dp)) {
        KatIcon("speaker",modifier=Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(tr("Как произнести"),fontSize=KatType.settingsLabel,fontWeight=FontWeight.Medium)
    }
}

@Composable internal fun PronunciationContent(text:String,language:String,beforeRead:()->Unit) {
    val context=LocalContext.current.applicationContext
    val lifecycle=LocalLifecycleOwner.current.lifecycle
    val speaker=remember(context,language,lifecycle){PracticeSpeaker(context,language)}
    DisposableEffect(speaker,lifecycle) {
        val observer=LifecycleEventObserver { _,event -> if(event==Lifecycle.Event.ON_PAUSE || event==Lifecycle.Event.ON_STOP)speaker.stop() }
        lifecycle.addObserver(observer)
        speaker.initialize()
        onDispose { lifecycle.removeObserver(observer);speaker.close() }
    }
    val pages by key(text,language) {
        produceState<List<String>?>(null) { value=withContext(Dispatchers.Default){pronunciationPages(text,language)} }
    }
    var page by remember(text,language){mutableIntStateOf(0)}
    var cyrillic by remember { mutableStateOf(false) }
    val list=pages
    val passage=list?.getOrNull(page).orEmpty()
    val hint by key(passage,language) {
        produceState<PronunciationHint?>(null) {
            value=if(passage.isBlank())PronunciationHint() else withContext(Dispatchers.IO) {
                try { PracticeGuide.reading(context,passage,language) }
                catch(_:Exception){PronunciationHint()}
                catch(_:LinkageError){PronunciationHint()}
            }
        }
    }
    LaunchedEffect(passage) { speaker.stop() }
    fun read(original:String) {
        if(!lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)||!speaker.available) return
        beforeRead()
        speaker.read(original)
    }
    Column(Modifier.fillMaxWidth().testTag("pronunciation.content"),verticalArrangement=Arrangement.spacedBy(14.dp)) {
        if(list==null) { CircularProgressIndicator();return@Column }
        if(list.isEmpty()) return@Column
        if(list.size>1) Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
            GlyphButton("back",tr("Назад"),"pronunciation.previous",page>0){speaker.stop();page--}
            Text("${page+1} / ${list.size}",modifier=Modifier.weight(1f).align(Alignment.CenterVertically),textAlign=androidx.compose.ui.text.style.TextAlign.Center)
            GlyphButton("next",tr("Далее"),"pronunciation.next",page+1<list.size){speaker.stop();page++}
        }
        if(speaker.available) {
            val spans=remember(passage,language) { pronunciationWords(passage,language) }
            val linked=buildAnnotatedString {
                append(passage)
                for(span in spans) addLink(
                    LinkAnnotation.Clickable("word-${span.first}",TextLinkStyles(SpanStyle(color=KatAccent))) { read(passage.substring(span)) },
                    span.first,span.last+1)
            }
            Text(linked,fontSize=20.sp,lineHeight=29.sp,modifier=Modifier.testTag("pronunciation.original"))
            TextButton(onClick={ if(speaker.playing)speaker.stop() else read(passage) },modifier=Modifier.testTag("pronunciation.slow")) {
                Text(tr(if(speaker.playing)"Остановить озвучку" else "Прослушать медленно"),fontSize=KatType.settingsLabel)
            }
            Note(tr("Коснитесь слова, чтобы его прослушать."))
        } else {
            SelectionContainer { Text(passage,fontSize=20.sp,lineHeight=29.sp,modifier=Modifier.testTag("pronunciation.original")) }
            if(speaker.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
            else Note(tr("Для этого языка нет установленного системного голоса."))
        }
        HorizontalDivider(color=Grouped)
        val result=hint
        if(result==null) CircularProgressIndicator()
        else {
            if(result.cyrillic!=null && result.latin!=null) {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                    SegmentedButton(selected=!cyrillic,onClick={cyrillic=false},shape=SegmentedButtonDefaults.itemShape(0,2),modifier=Modifier.testTag("pronunciation.latin")) {
                        Text(if(language=="en")"IPA" else tr("Латиницей"))
                    }
                    SegmentedButton(selected=cyrillic,onClick={cyrillic=true},shape=SegmentedButtonDefaults.itemShape(1,2),modifier=Modifier.testTag("pronunciation.cyrillic")) {
                        Text(tr("Русскими буквами"))
                    }
                }
            }
            result.latin?.let { latin ->
                SelectionContainer { Text(if(cyrillic)result.cyrillic ?: latin else latin,
                    fontSize=20.sp,lineHeight=29.sp,modifier=Modifier.fillMaxWidth().testTag("pronunciation.reading")) }
            }
            if(language=="en" && result.latin!=null) Note(tr("Американское словарное произношение; в речи возможны варианты."))
            if(language=="en" && (result.unknown || result.latin==null)) Note(tr("Слова без словарного произношения и числа оставлены в оригинале."))
            if(language!="en" && result.latin==null) Note(tr("Подсказка по произношению для этого языка недоступна."))
            if(cyrillic && result.cyrillic!=null) {
                Note(tr("Приблизительное чтение"))
                if(language=="zh" || language=="vi") result.latin?.let { SelectionContainer { Text(it,fontSize=KatType.settingsLabel) } }
            }
            if(language=="zh" && result.latin!=null) Note(tr("Пиньинь: ā ровный, á восходящий, ǎ нисходяще-восходящий, à нисходящий."))
            if(language=="vi" && result.latin!=null) Note(tr("Вьетнамские тоны: a ровный, à нисходящий, á восходящий, ả с изгибом, ã прерывистый, ạ низкий краткий."))
            if(result.thaiTones) Note(tr("→ средний · ˩ низкий · ↘ нисходящий · ˥ высокий · ↗ восходящий. Двоеточие удлиняет гласную."))
        }
    }
}
