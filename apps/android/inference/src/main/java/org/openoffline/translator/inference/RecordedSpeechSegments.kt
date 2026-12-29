package org.openoffline.translator.inference

/** Partition an entire recording; VAD selects pauses but never discards audio. */
object RecordedSpeechSegments {
    data class Slice(val start:Int,val end:Int,val overlapsPrevious:Boolean=false)
    const val RATE=16000
    const val WINDOW=512
    fun detect(samples:FloatArray,modelPath:String,guard:()->Unit):List<Slice> {
        if(samples.size<=30*RATE)return listOf(Slice(0,samples.size))
        val detector=MediaNative.vadCreate(modelPath.toByteArray(Charsets.UTF_8))
        check(detector!=0L) { "Speech boundary detector unavailable" }
        try {
            val activity=BooleanArray((samples.size+WINDOW-1)/WINDOW)
            val frame = FloatArray(WINDOW)
            for(i in activity.indices) {
                guard()
                val start=i*WINDOW
                val input = if (samples.size - start >= WINDOW)
                    samples.copyInto(frame, 0, start, start + WINDOW)
                else samples.copyOfRange(start, samples.size)
                activity[i]=MediaNative.vadAccept(detector,input)
            }
            return plan(samples.size,activity)
        } finally { MediaNative.vadFree(detector) }
    }
    fun plan(size:Int,activity:BooleanArray):List<Slice> {
        require(size>0)
        val pauses=mutableListOf<Int>()
        var quiet=-1
        for(i in 0..activity.size) {
            val speech=i<activity.size && activity[i]
            if(!speech && quiet<0)quiet=i
            if(speech && quiet>=0) {
                if(quiet>0 && i-quiet>=11)pauses+=((quiet+i)*WINDOW/2).coerceAtMost(size)
                quiet=-1
            }
        }
        val result=mutableListOf<Slice>();var start=0;var overlap=false
        while(start<size) {
            val maximum=minOf(size,start+30*RATE)
            val pause=pauses.firstOrNull { it>=start+15*RATE && it<=maximum && it<size-3*RATE }
            val end=pause ?: maximum
            result+=Slice(start,end,overlap)
            if(end==size)break
            overlap=pause==null
            start=if(overlap)end-RATE/2 else end
        }
        return result
    }
    /** Only forced cuts overlap. Ordinary pauses retain intentional repeated words. */
    fun append(previous:String,next:String,overlap:Boolean):String {
        val delta = newWords(previous, next, overlap)
        if (previous.isBlank()) return delta
        if (delta.isEmpty()) return previous
        return "$previous $delta"
    }

    /** A cut can only replay audio from the immediately preceding slice. A
     * silent slice breaks the chain, even if the next cut has an overlap. */
    internal class TranscriptBuffer {
        private val result = StringBuilder()
        private var previous = ""
        fun add(raw: String, overlap: Boolean) {
            val delta = newWords(previous, raw, overlap)
            previous = raw
            if (delta.isEmpty()) return
            if (result.isNotEmpty()) result.append(' ')
            result.append(delta)
        }
        override fun toString() = result.toString()
    }

    private val spaces = Regex("\\s+")

    /** Translate only the new source words, never the repeated context. */
    fun newWords(previous: String, next: String, overlap: Boolean): String {
        if (previous.isBlank() || next.isBlank() || !overlap) return next.trim()
        val a=previous.trim().split(spaces);val b=next.trim().split(spaces)
        return b.drop(sharedWords(a, b)).joinToString(" ")
    }

    /** Number of complete words shared by the previous suffix and next prefix. */
    fun sharedWords(a: List<String>, b: List<String>): Int {
        // Ignore sentence punctuation, but keep signs, units and internal
        // separators: 12.50, 1250 and -1250 are different values.
        fun key(word: String): String {
            val body = if (word.any(Char::isDigit)) word.trimEnd { it in ".,;:!?…。，；：！？؟۔।॥" }
                else word.trim { it in ".,;:!?…。，；：！？؟۔।॥\"'“”‘’«»()[]{}「」『』" }
            return body.lowercase()
        }
        val count = minOf(12, a.size, b.size)
        val left = a.takeLast(count).map(::key)
        val right = b.take(count).map(::key)
        return (count downTo 1).firstOrNull { n ->
            (0 until n).all { left[count - n + it] == right[it] } &&
                (0 until n).any { right[it].any(Char::isLetterOrDigit) }
        } ?: 0
    }
}
