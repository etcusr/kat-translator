package org.openoffline.translator.android

import org.json.JSONTokener

/** Presentation only; never the authority for translation, language or side effects. */
internal object OnlineTextPreview {
    const val BYTE_LIMIT=64*1024
    fun translationPrefix(json:String, paragraphs:ParagraphTranslation?=null):String? {
        val bytes=json.toByteArray(Charsets.UTF_8)
        if(bytes.size>BYTE_LIMIT)return null
        val scanner=Scanner(bytes)
        try {
            scanner.value(Role.ROOT,0);scanner.spaces()
            if(!scanner.end)return null
        } catch(_:Incomplete) { }
        catch(_:Exception) { return null }
        if(paragraphs!=null) {
            if(scanner.parts.size>paragraphs.parts.size)return null
            return paragraphs.join(scanner.parts).takeIf { it.isNotBlank() }
        }
        return scanner.parts.joinToString("\n\n").takeIf { it.isNotEmpty() }
    }
    private class Incomplete:Exception()
    private class Invalid:Exception()
    private enum class Role { ROOT,BLOCKS,BLOCK,TRANSLATION,OTHER }
    private class Scanner(private val bytes:ByteArray) {
        private var position=0
        val parts=mutableListOf<String>()
        val end get()=position==bytes.size
        private fun at(i:Int)=bytes[i].toInt() and 255
        private fun whitespace(b:Int)=b==9 || b==10 || b==13 || b==32
        fun spaces(){ while(!end && whitespace(at(position)))position++ }
        private fun peek():Int { spaces();if(end)throw Incomplete();return at(position) }
        private fun take(byte:Int){if(peek()!=byte)throw Invalid();position++}
        fun value(role:Role,depth:Int) {
            if(depth>32)throw Invalid()
            val byte=peek()
            if((role==Role.ROOT || role==Role.BLOCK) && byte!=123 ||
                role==Role.BLOCKS && byte!=91 || role==Role.TRANSLATION && byte!=34)throw Invalid()
            when(byte) {
                123->obj(role,depth)
                91->array(role,depth)
                34->{val (text,closed)=string();if(role==Role.TRANSLATION)parts+=text;if(!closed)throw Incomplete()}
                else->{
                    val start=position
                    while(!end && !whitespace(at(position)) && at(position)!=44 && at(position)!=93 && at(position)!=125)position++
                    if(position==start)throw Invalid()
                    if(end)throw Incomplete()
                    val token=String(bytes,start,position-start,Charsets.UTF_8)
                    // Skip metadata primitives, not unquoted arbitrary words.
                    if(token !in listOf("true","false","null") &&
                        !Regex("-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?").matches(token))throw Invalid()
                }
            }
        }
        private fun obj(role:Role,depth:Int) {
            take(123)
            if(peek()==125){position++;return}
            val seen=mutableSetOf<String>()
            while(true) {
                if(peek()!=34)throw Invalid()
                val (key,closed)=string()
                if(!closed)throw Incomplete()
                if(!seen.add(key))throw Invalid()
                take(58)
                val child=if(role==Role.ROOT && key=="blocks")Role.BLOCKS else if(role==Role.BLOCK && key=="translation")Role.TRANSLATION else Role.OTHER
                value(child,depth+1)
                val byte=peek();position++
                if(byte==125)return
                if(byte!=44)throw Invalid()
            }
        }
        private fun array(role:Role,depth:Int) {
            take(91)
            if(peek()==93){position++;return}
            var count=0
            while(true) {
                count++
                if(role==Role.BLOCKS && count>256)throw Invalid()
                value(if(role==Role.BLOCKS)Role.BLOCK else Role.OTHER,depth+1)
                val byte=peek();position++
                if(byte==93)return
                if(byte!=44)throw Invalid()
            }
        }
        private fun hex(start:Int):Int {
            if(start+4>bytes.size)throw Incomplete()
            var value=0
            for(i in start until start+4) {
                val digit=when(val b=at(i)) { in 48..57->b-48;in 65..70->b-55;in 97..102->b-87;else->throw Invalid() }
                value=(value shl 4) or digit
            }
            return value
        }
        private fun decode(token:String):String=JSONTokener(token).nextValue() as? String ?: throw Invalid()
        private fun string():Pair<String,Boolean> {
            val start=position
            take(34)
            var safe=position
            try {
                while(!end) {
                    val byte=at(position)
                    if(byte==34){position++;return decode(String(bytes,start,position-start,Charsets.UTF_8)) to true}
                    if(byte<32)throw Invalid()
                    if(byte==92) {
                        if(position+1>=bytes.size)throw Incomplete()
                        val escape=at(position+1)
                        if(escape==117) {
                            val code=hex(position+2)
                            position+=6
                            if(code in 0xD800..0xDBFF) {
                                if(position+2>bytes.size)throw Incomplete()
                                if(at(position)!=92 || at(position+1)!=117)throw Invalid()
                                if(hex(position+2) !in 0xDC00..0xDFFF)throw Invalid()
                                position+=6
                            } else if(code in 0xDC00..0xDFFF)throw Invalid()
                        } else {
                            if(escape!=34 && escape!=92 && escape!=47 && escape!=98 && escape!=102 && escape!=110 && escape!=114 && escape!=116)throw Invalid()
                            position+=2
                        }
                    } else position++
                    safe=position
                }
            } catch(_:Incomplete) { }
            return decode(String(bytes,start,safe-start,Charsets.UTF_8)+"\"") to false
        }
    }
}

/** One provisional output sequence, never a full-response parser. */
internal class OnlineTextPreviewStream(private val paragraphs:ParagraphTranslation?=null) {
    sealed interface Update {
        data object Unchanged:Update
        data class Show(val text:String?):Update
    }
    private data class Identity(val item:String?,val output:Int?,val content:Int?)
    private var identity:Identity?=null
    private val buffer=StringBuilder()
    private var byteCount=0
    private var lastCheck=Double.NEGATIVE_INFINITY
    private var shown:String?=null
    private var stopped=false

    fun receive(line:String,elapsed:Double):Update {
        if(stopped || !line.startsWith("data:") || !line.contains("response.output_text.delta"))return Update.Unchanged
        val event=PlanWire.diagnosticEvent(line) ?: return Update.Unchanged
        return receive(event,elapsed)
    }

    fun receive(event:org.json.JSONObject,elapsed:Double):Update {
        if(stopped || event.optString("type")!="response.output_text.delta")return Update.Unchanged
        val delta=event.opt("delta") as? String ?: return Update.Unchanged
        if(delta.isEmpty())return Update.Unchanged
        val item=event.opt("item_id") as? String
        fun index(key:String):Int? {
            val value=event.opt(key) as? Number ?: return null
            val n=value.toInt()
            return n.takeIf { it>=0 && value.toDouble()==it.toDouble() }
        }
        val output=index("output_index");val content=index("content_index")
        if(event.has("item_id") && item==null || event.has("output_index") && output==null ||
            event.has("content_index") && content==null)return stopAndClear()
        val next=Identity(item,output,content)
        if(identity!=null && identity!=next)return stopAndClear()
        identity=next
        val bytes=delta.toByteArray(Charsets.UTF_8).size
        if(bytes>OnlineTextPreview.BYTE_LIMIT-byteCount)return stopAndClear()
        byteCount+=bytes;buffer.append(delta)
        if(!(shown==null && byteCount<=2048) && elapsed-lastCheck<0.1)return Update.Unchanged
        return publish(elapsed)
    }
    fun flush(elapsed:Double):Update=if(stopped)Update.Unchanged else publish(elapsed)
    private fun publish(elapsed:Double):Update {
        lastCheck=elapsed
        val next=OnlineTextPreview.translationPrefix(buffer.toString(),paragraphs)
        if(next==shown)return Update.Unchanged
        shown=next
        return Update.Show(next)
    }
    private fun stopAndClear():Update {stopped=true;buffer.clear();shown=null;return Update.Show(null)}
}

/** Approximate input work size, not the UI's visible grapheme count. */
internal object LocalTextPreviewPolicy {
    private const val MINIMUM=250
    fun accepts(text:String):Boolean {
        // Only scan the ambiguous UTF-16 length interval.
        if(text.length<MINIMUM)return false
        if(text.length>=MINIMUM*2)return true
        return text.codePointCount(0,text.length)>=MINIMUM
    }
}
