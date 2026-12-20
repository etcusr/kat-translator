package org.openoffline.translator.android

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ChatPlanTest {
    @Test fun loginCallbackIsBoundToOneRegistration() {
        val a=PlanLogin(33444,"host",null)
        val b=PlanLogin(33445,"host","registered")
        assertNotEquals(a.verifier,b.verifier)
        assertFalse(a.url.contains(a.verifier))
        assertTrue(a.url.contains("agent_name_hint"))
        assertFalse(b.url.contains("agent_name_hint"))
        val callback=a.redirect+"?state="+a.state+"&code=ok"
        assertThrows(IllegalArgumentException::class.java) { a.resolve(callback) }
        assertThrows(IllegalArgumentException::class.java) { a.resolve(callback+"&client_id=dynamic_agent_client") }
        val issued=callback+"&client_id=registered"
        assertEquals("registered" to "ok",a.resolve(issued))
        assertThrows(IllegalArgumentException::class.java) { b.resolve(issued) }
        assertThrows(IllegalArgumentException::class.java) { a.resolve(issued+"&state=x") }
        assertThrows(IllegalArgumentException::class.java) { a.resolve(issued+"&error=denied") }
        val again=b.redirect+"?state="+b.state+"&code=other"
        assertEquals("registered" to "other",b.resolve(again))
        assertThrows(IllegalArgumentException::class.java) { b.resolve(again+"&client_id=another") }
    }

    @Test fun quickSwitchShowsActualSelectionAndRespectsPriorApproval() {
        PlanMode.entries.forEach { mode ->
            assertTrue(mode in mode.quickChoices)
            assertEquals(PlanMode.OFFLINE,mode.quickChoices.first())
            assertEquals(PlanMode.ONLINE,mode.quickChoices.last())
            PlanMode.entries.forEach { next ->
                val consent=PlanConsent(false,false).approve(mode)
                val needsConsent = next!=PlanMode.OFFLINE && (mode==PlanMode.OFFLINE || next==PlanMode.ONLINE && mode!=PlanMode.ONLINE)
                assertEquals(needsConsent,consent.requires(next))
            }
        }
    }

    @Test fun everyOnlineLanguageCanBeRequestedWithoutLocalModels() {
        for (language in TranslationLanguages.online) {
            val peer = if (language.id == "ru") "en" else "ru"
            for ((from,to) in listOf(peer to language.id, language.id to peer)) {
                val data = JSONObject(PlanWire.request("test", from, to, "Hello", null))
                val instructions = data.getString("instructions")
                assertTrue(instructions.contains("from $from to $to."))
                if (language.id.length > 2) assertTrue(instructions.contains(language.english))
            }
        }
        assertFalse(TranslationLanguages.canUseOffline("ban", "en"))
        assertFalse(TranslationLanguages.canUseOffline("auto", "en", DialogPair("ban","en")))
        assertTrue(TranslationLanguages.canUseOffline("auto", "fi"))
        val request = JSONObject(PlanWire.request("test", "auto", "en", "Hello", null, DialogPair("ban","en")))
        assertTrue(request.getString("instructions").contains("Balinese"))
    }

    @Test fun separateImageAndTextRequests() {
        val catalog="""{"models":[{"slug":"a","visibility":"hide"},{"slug":"t","visibility":"list","input_modalities":["text"]},{"slug":"i","visibility":"list","input_modalities":["image"]}]}"""
        assertEquals("t",PlanWire.model(catalog,false))
        assertEquals("i",PlanWire.model(catalog,true))
        val data=JSONObject(PlanWire.request("i","auto","ru",null,byteArrayOf(1,2,3)))
        assertFalse(data.getBoolean("store"))
        assertTrue(data.getBoolean("stream"))
        assertEquals(setOf("store","stream","model","input","instructions"),data.keys().asSequence().toSet())
        val part=data.getJSONArray("input").getJSONObject(0).getJSONArray("content").getJSONObject(0)
        assertEquals("input_image",part.getString("type"))
        assertEquals("data:image/jpeg;base64,AQID",part.getString("image_url"))
        assertThrows(IllegalArgumentException::class.java) { PlanWire.request("i","en","ru","test",byteArrayOf(1)) }
    }

    private fun event(body:String):String =
        "data: "+"""{"type":"response.completed","response":{"status":"completed","output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"""+
            JSONObject.quote(body)+"}]}]}}\r\n\r\ndata: [DONE]\n"

    @Test fun pairedRequestAndResponse() {
        val pair=DialogPair("ru","vi")
        for (text in listOf(null,"Xin chào")) {
            val request=JSONObject(PlanWire.request("test","auto","vi",text,if(text==null)byteArrayOf(1) else null,pair))
            assertEquals(1,request.getJSONArray("input").length())
            assertTrue(request.getString("instructions").contains("from ru to vi or from vi to ru"))
            assertFalse(request.getBoolean("store"))
            val body="""{"language":"vi","target":"ru","blocks":[{"translation":"Привет","original":"Xin chào","box":[0,0,1,1]}]}"""
            assertEquals("vi",PlanWire.parse(event(body),text,"auto",pair).source)
            for (bad in listOf(body.replace("ru","vi"),body.replace("vi","en"),body.replace("target","ignored"),
                """{"language":"und","target":"und","blocks":[]}""")) {
                assertThrows(ChooseDirection::class.java) { PlanWire.parse(event(bad),text,"auto",pair) }
            }
        }
    }

    @Test fun partialDuplicateAndBrokenBoxesAreRejected() {
        val wire=event("""{"language":"en","blocks":[{"translation":"Привет"}]}""")
        val answer=PlanWire.parse(wire,"Hello","auto")
        assertEquals("Привет",answer.translations.single())
        assertEquals("en",answer.source)
        assertThrows(IllegalArgumentException::class.java) { PlanWire.parse(wire+wire,"Hello","en") }
        assertThrows(IllegalArgumentException::class.java) { PlanWire.parse("data: [DONE]","Hello","en") }
        val image=event("""{"language":"en","blocks":[{"original":"Sign","translation":"Знак","box":[0.05,0.2,0.7,0.4]}]}""")
        assertEquals(0.75f,PlanWire.parse(image,null,"auto").blocks.single().right,0.0001f)
        assertThrows(IllegalArgumentException::class.java) { PlanWire.parse(image.replace("0.7","0.99"),null,"auto") }
    }

    @Test fun refreshOnlyClearsInvalidGrants() {
        val bad="""{"error":{"code":"invalid_grant"}}"""
        assertEquals(PlanIssue.SIGN_IN,PlanIssue.refreshError(400,bad))
        assertEquals(PlanIssue.NETWORK,PlanIssue.refreshError(503,bad))
        assertEquals(PlanIssue.NETWORK,PlanIssue.refreshError(401,""))
        assertEquals(PlanIssue.PERMISSION,PlanIssue.refreshError(400,"""{"error":"invalid_client"}"""))
    }

    @Test fun fallbackOnlyForRecoverableProblems() {
        for(status in listOf(401,403,429,503))assertTrue(PlanIssue.fromStatus(status).fallback)
        assertFalse(PlanIssue.INVALID.fallback)
        assertFalse(PlanIssue.REFUSED.fallback)
        val event="""data: {"type":"error","code":"subscription_sharing_usage_limit_exceeded"}"""
        assertEquals(PlanIssue.LIMIT,assertThrows(PlanException::class.java) { PlanWire.parse(event,"a","en") }.issue)
    }
}
