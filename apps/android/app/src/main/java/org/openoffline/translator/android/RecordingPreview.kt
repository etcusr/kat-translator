package org.openoffline.translator.android

/** Phrase ledger shared by the main recording ticker and the one native worker.
 * Like iOS, boundaries need one second of silence and at least two seconds of audio.
 * A snapshot is capped at 30 seconds; a longer unfinished phrase falls back to final ASR.
 * Recognizers without punctuation (GigaAM) rely on the silence boundary alone: [punctuated] is false.
 * [recognizer] pins the same package for phrases, the tail and complete-record verification.
 */
class RecordingPreview(val source:String,val target:String,val verify:Boolean,val speak:Boolean,val punctuated:Boolean=true,val recognizer:String?=null) {
    data class Block(val source:String,val translation:String)
    data class Prepared(val end:Int,val language:String?,val blocks:List<Block>) {
        val sourceText get()=blocks.joinToString(" ") { it.source }
        val translation get()=blocks.joinToString(" ") { it.translation }
    }
    private var committed=0
    private var lastOfferedSpeech=0
    private var inFlight=false
    private var language:String?=null
    private val blocks=mutableListOf<Block>()
    @Volatile var cancelled=false;private set
    @Volatile var suspended=false;private set
    @Synchronized fun next(position:Int,speechEnd:Int):IntRange? {
        if(cancelled || suspended || inFlight || speechEnd<=lastOfferedSpeech || position-speechEnd<16000 || position-committed<32000)return null
        if(position-committed>480000) { suspended=true;return null }
        lastOfferedSpeech=speechEnd;inFlight=true
        return committed until position
    }
    @Synchronized fun commit(range:IntRange,text:String,translated:String,detected:String):Boolean {
        inFlight=false
        if(cancelled || suspended || range.first!=committed || !accepts(text) || translated.isBlank())return false
        committed=range.last+1;language=language ?: detected
        blocks+=Block(text.trim(),translated.trim());return true
    }
    fun accepts(text:String)=if(punctuated)completeSentence(text) else text.isNotBlank()
    @Synchronized fun finishAttempt() { inFlight=false }
    @Synchronized fun suspend() { suspended=true }
    @Synchronized fun cancel() { cancelled=true;suspended=true }
    @Synchronized fun prepared()=Prepared(committed,language,blocks.toList())
    companion object {
        private const val TERMINAL = ".!?。！？؟۔।॥"
        private const val CLOSING = ")]}»\"'”’」』）】"

        /** Ignore closing quotes for the boundary check, never for the transcript. */
        private fun ending(text:String) = text.indexOfLast { !it.isWhitespace() && it !in CLOSING }
        fun completeSentence(text:String):Boolean {
            val end=ending(text)
            // ASR marks a trailing fragment with either “…” or three periods.
            return end>=0 && text[end] in TERMINAL && !text.startsWith("...",end-2)
        }
        /** Unpunctuated phrase text as a sentence: capital first letter and a final period, so the translator sees a boundary. */
        fun sentence(text:String):String {
            val trimmed=text.trim();if(trimmed.isEmpty())return trimmed
            val capital=trimmed.replaceFirstChar { it.titlecase() }
            val end=ending(capital)
            return if(end<0 || capital[end] in TERMINAL || capital[end] in ",;:…،؛，；：")capital else "$capital."
        }
    }
}
