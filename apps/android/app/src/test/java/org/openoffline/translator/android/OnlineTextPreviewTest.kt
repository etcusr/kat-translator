package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class OnlineTextPreviewTest {
    @Test fun localWorkSizeUsesCodePointsNotUtf16OrGraphemes() {
        assertFalse(LocalTextPreviewPolicy.accepts("a".repeat(249)))
        assertTrue(LocalTextPreviewPolicy.accepts("a".repeat(250)))
        assertFalse(LocalTextPreviewPolicy.accepts("a".repeat(120)+"😀".repeat(65)))
        assertTrue(LocalTextPreviewPolicy.accepts("a".repeat(185)+"😀".repeat(65)))
        assertTrue(LocalTextPreviewPolicy.accepts("e\u0301".repeat(125)))
    }
    @Test fun everyPrefixProducesOnlyTranslationContent() {
        val wire="""{"language":"en","other":{"blocks":[{"translation":"DO NOT SHOW"}]},"blocks":[{"original":"SECRET","translation":"Привет \"мир\"\n\uD83D\uDE00"},{"translation":"第二段"}]}"""
        val expected="Привет \"мир\"\n😀\n\n第二段"
        val shown=(0..wire.length).mapNotNull{OnlineTextPreview.translationPrefix(wire.take(it))}
        assertTrue(shown.all { expected.startsWith(it) })
        assertEquals(expected,shown.last())
        assertTrue("Привет" in shown)
        assertTrue(shown.size>10)
    }
    @Test fun streamedDeltasAreThrottledAndRemainProvisional() {
        fun line(value:String,item:String="a",type:String="response.output_text.delta") =
            "data: "+org.json.JSONObject().put("type",type).put("delta",value).put("item_id",item)
                .put("output_index",0).put("content_index",0).toString()+"\r\n"
        val stream=OnlineTextPreviewStream()
        assertEquals(OnlineTextPreviewStream.Update.Unchanged,stream.receive(line("secret",type="response.reasoning_text.delta"),0.0))
        assertEquals(OnlineTextPreviewStream.Update.Show("Пер"),stream.receive(line("""{"blocks":[{"translation":"Пер"""),0.01))
        assertEquals(OnlineTextPreviewStream.Update.Unchanged,stream.receive(line("евод"),0.02))
        assertEquals(OnlineTextPreviewStream.Update.Show("Перевод"),stream.flush(0.03))
        assertEquals(OnlineTextPreviewStream.Update.Show(null),stream.receive(line("wrong","b"),0.2))
        assertEquals(OnlineTextPreviewStream.Update.Unchanged,stream.receive(line("late"),0.3))
        var now=0.0;val seen=mutableListOf<String?>()
        val receiver=PlanStreamTiming({seen+=it}) { now }
        fun feed(value:String) { for(byte in value.toByteArray(Charsets.UTF_8))receiver.receive(byteArrayOf(byte),1) }
        feed(line("""{"language":"en","blocks":[{"translation":"Привет"""))
        assertEquals(listOf("Привет"),seen)
        now=0.02;feed(line(""" мир"}]}"""))
        assertEquals(listOf("Привет"),seen)
        now=0.04;feed("""data: {"type":"response.completed","response":{"status":"completed","output":[]}}"""+"\n")
        assertEquals(listOf("Привет","Привет мир"),seen)
        assertThrows(org.json.JSONException::class.java) {
            PlanWire.parse("""data: {"type":"response.completed","response":{"status":"completed","output":[]}}"""+"\n","Hello","en")
        }
    }
    @Test fun tooLongPreviewClearsInsteadOfLeavingStaleTextOnScreen() {
        val stream=OnlineTextPreviewStream()
        fun part(value:String)=org.json.JSONObject().put("type","response.output_text.delta").put("delta",value)
        val prefix="""{"blocks":[{"translation":"Almost"""
        assertEquals(OnlineTextPreviewStream.Update.Show("Almost"),stream.receive(part(prefix),0.0))
        assertEquals(OnlineTextPreviewStream.Update.Show(null),
            stream.receive(part("界".repeat(OnlineTextPreview.BYTE_LIMIT/3)),0.1))
        assertEquals(OnlineTextPreviewStream.Update.Unchanged,stream.receive(part("more"),0.2))
        assertEquals(OnlineTextPreviewStream.Update.Unchanged,stream.flush(0.3))
    }

    @Test fun malformedAndUnrelatedContentRemainHidden() {
        assertNull(OnlineTextPreview.translationPrefix("""{"translation":"never"}"""))
        assertNull(OnlineTextPreview.translationPrefix("""{"blocks":[{"original":"never"""))
        assertNull(OnlineTextPreview.translationPrefix("""{"blocks":[{"translation":"bad\q"""))
        assertNull(OnlineTextPreview.translationPrefix("""{"blocks":[{"translation":"bad\uDE00"""))
        assertNull(OnlineTextPreview.translationPrefix("""{"blocks":[{"translation":"one","translation":"two"""))
        assertNull(OnlineTextPreview.translationPrefix("a".repeat(OnlineTextPreview.BYTE_LIMIT+1)))
        assertEquals("safe",OnlineTextPreview.translationPrefix("""{"blocks":[{"translation":"safe\uD83D\uDE"""))
        assertEquals("safe😀",OnlineTextPreview.translationPrefix("""{"blocks":[{"translation":"safe\uD83D\uDE00"""))
    }
}
