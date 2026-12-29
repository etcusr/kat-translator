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

    @Test fun optInFastTextAndFirstDelta() {
        val catalog="""{"models":[{"slug":"normal","visibility":"list","input_modalities":["text","image"]},{"slug":"gpt-6-luna","visibility":"list","input_modalities":["text"],"supported_reasoning_levels":[{"effort":"low"}]}]}"""
        assertEquals(PlanWire.ModelSelection("normal",false),PlanWire.select(catalog,false))
        val selected=PlanWire.select(catalog,false,true)
        assertEquals(PlanWire.ModelSelection("gpt-6-luna",true),selected)
        val body=JSONObject(PlanWire.request(selected.model,"zh","ru","甲\n\n乙",null,reasoningLow=selected.low))
        assertEquals("low",body.getJSONObject("reasoning").getString("effort"))
        assertTrue(body.getString("instructions").contains("all 2 nonempty source paragraphs"))
        assertEquals(PlanWire.ModelSelection("normal",false),PlanWire.select(catalog,true,true))
        val onlyDefault="""{"models":[{"slug":"normal","visibility":"list","supported_reasoning_levels":[{"effort":"low"}]}]}"""
        assertEquals(PlanWire.ModelSelection("normal",true),PlanWire.select(onlyDefault,false,true))
        assertEquals(PlanWire.ModelSelection("normal",false),PlanWire.select("""{"models":[{"slug":"normal","visibility":"list"}]}""",false,true))
        assertTrue(PlanWire.isTextDelta("""data: {"type":"response.output_text.delta","delta":"a"}"""))
        assertFalse(PlanWire.isTextDelta("""data: {"type":"response.reasoning_text.delta","delta":"a"}"""))
        assertFalse(PlanWire.isTextDelta("data: [DONE]"))
    }

    @Test fun completionLineTimingAcrossUtf8ChunksDoesNotAuthorizeResponse() {
        var time=0.0
        val timing=PlanStreamTiming { time }
        fun feed(text:String) {
            // Split even multibyte UTF-8 and CRLF, and exercise the exact chunk length.
            for(byte in text.toByteArray(Charsets.UTF_8))timing.receive(byteArrayOf(byte,1),1)
        }
        feed("event: response.completed\r\n")
        feed("""data: {"type":"response.reasoning_text.delta","delta":"response.completed"}"""+"\n")
        assertNull(timing.firstTextSeconds)
        assertNull(timing.completionTail(1.0))
        time=0.5
        feed("""data: {"type":"response.output_text.delta","delta":"Привет"}"""+"\r\n")
        assertEquals(0.5,timing.firstTextSeconds!!,0.0)
        time=1.0
        feed("""data: {"type":"response.completed","response":{"status":"incomplete","output":[]}}"""+"\n")
        assertNull(timing.completedSeconds)
        val wire=event("""{"language":"en","blocks":[{"translation":"Привет"}]}""")
        time=2.0
        feed(wire)
        assertEquals(2.0,timing.completedSeconds!!,0.0)
        assertEquals(0.75,timing.completionTail(2.75)!!,0.0)
        assertEquals(listOf("Привет"),PlanWire.parse(wire,"Hello","en").translations)
        val marker=wire.lineSequence().first()
        assertTrue(PlanWire.isCompletionLine(marker))
        assertFalse(PlanWire.isCompletionLine("""data: {"type":"response.completed","response":{"status":"completed"}}"""))
        assertFalse(PlanWire.isCompletionLine("data: response.completed"))
        val late=marker+"\n"+"""data: {"type":"response.failed"}"""+"\n"
        assertThrows(PlanException::class.java) { PlanWire.parse(late,"Hello","en") }
        val duplicate=marker+"\n"+marker+"\n"
        assertThrows(IllegalArgumentException::class.java) { PlanWire.parse(duplicate,"Hello","en") }
    }

    @Test fun onlineToneIsTrustedAndNaturalPreservesTheExistingWireFormat() {
        val phrase="Please keep the 17:00 meeting."
        val pair=DialogPair("en","ru")
        for (tone in TranslationTone.entries) {
            assertEquals(tone,TranslationTone.saved(tone.preferenceValue))
            assertEquals(TranslationTone.NATURAL,tone.effective(PlanMode.OFFLINE))
            assertEquals(TranslationTone.NATURAL,tone.effective(PlanMode.AUTOMATIC))
            assertEquals(tone,tone.effective(PlanMode.ONLINE))
            for ((text,jpeg) in listOf(phrase to null,null to byteArrayOf(1,2,3))) {
                val natural=JSONObject(PlanWire.request("test","auto","ru",text,jpeg,pair))
                val styled=JSONObject(PlanWire.request("test","auto","ru",text,jpeg,pair,tone))
                assertEquals(natural.getJSONArray("input").toString(),styled.getJSONArray("input").toString())
                assertEquals(natural.keys().asSequence().toSet(),styled.keys().asSequence().toSet())
                val instructions=styled.getString("instructions")
                assertTrue(instructions.contains("from en to ru or from ru to en"))
                if(tone.instruction==null)assertEquals(natural.getString("instructions"),instructions)
                else {
                    assertTrue(instructions.contains("Translation style: "+tone.instruction))
                    assertTrue(instructions.contains("Preserve facts, names, negations, numbers and dates."))
                }
            }
        }
        assertEquals(TranslationTone.NATURAL,TranslationTone.saved("invalid value"))
        assertEquals(TranslationTone.NATURAL,TranslationTone.saved(null))
    }

    private fun event(body:String):String =
        "data: "+"""{"type":"response.completed","response":{"status":"completed","output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"""+
            JSONObject.quote(body)+"}]}]}}\r\n\r\ndata: [DONE]\n"

    @Test fun networkChunksKeepParagraphsAndValidateTheVeryLastFrame() {
        val body="""{"language":"en-US","blocks":[{"translation":"Первый"},{"translation":"Второй"},{"translation":"Станция 🚉"}]}"""
        val original="First\r\nSecond\n\n\nStation"
        val expected="Первый\nВторой\n\n\nСтанция 🚉"
        val delta="data: "+JSONObject().put("type","response.output_text.delta").put("delta",body)
        val completion=event(body).substringBefore('\r')
        for(newline in listOf("\n","\r","\r\n")) {
            for(width in listOf(1,7,8192)) {
                val response=PlanWire.Response(original,"auto")
                val shown=mutableListOf<String?>()
                val timing=PlanStreamTiming({shown+=it},response) { 0.1 }
                // Omit both the newline and [DONE]. The completion itself is authoritative at EOF.
                val wire="\uFEFF"+delta+newline+newline+completion
                val bytes=wire.toByteArray()
                for(start in bytes.indices step width) {
                    val count=minOf(bytes.size-start,width)
                    val chunk=ByteArray(width) { 10 }
                    bytes.copyInto(chunk,0,start,start+count)
                    timing.receive(chunk,count)
                }
                timing.finish()
                val answer=response.finish()
                assertEquals("en",answer.source)
                assertEquals(original,answer.blocks.single().text)
                assertEquals(expected,answer.translations.single())
                assertEquals(listOf(expected),shown)
                assertEquals(0.1,timing.firstTextSeconds!!,0.0)
                assertEquals(0.1,timing.completedSeconds!!,0.0)
            }
        }
    }

    @Test fun completionDoesNotHideLateErrorsOrDuplicateOutput() {
        val body="""{"language":"en","blocks":[{"translation":"Привет"}]}"""
        val marker=event(body).substringBefore('\r')
        fun streamed(text:String):PlanAnswer {
            val response=PlanWire.Response("Hello","en")
            val timing=PlanStreamTiming(response=response) { 0.1 }
            val data="data: "+JSONObject().put("type","response.output_text.delta").put("delta",body)+"\n"
            val bytes=(data+text).toByteArray()
            timing.receive(bytes,bytes.size)
            timing.finish()
            return response.finish()
        }
        assertThrows(IllegalArgumentException::class.java) { streamed("data: [DONE]") }
        assertThrows(IllegalArgumentException::class.java) { streamed("$marker\n$marker") }
        assertThrows(IllegalArgumentException::class.java) { streamed(event(body)+marker) }
        assertThrows(org.json.JSONException::class.java) { streamed(event(body+body)) }
        assertThrows(org.json.JSONException::class.java) { streamed("$marker garbage") }
        val error=assertThrows(PlanException::class.java) { streamed(marker+"\ndata: "+"""{"type":"response.failed"}""") }
        assertEquals(PlanIssue.INVALID,error.issue)
        val refusal=assertThrows(PlanException::class.java) { streamed(marker+"\ndata: "+"""{"type":"response.refusal.delta"}""") }
        assertEquals(PlanIssue.REFUSED,refusal.issue)
    }

    @Test fun regionalTagsRespectBothSidesAndDoNotConfuseScripts() {
        fun parsed(from:String,to:String,pair:DialogPair):String {
            val body="""{"language":"$from","target":"$to","blocks":[{"translation":"example"}]}"""
            return PlanWire.parse(event(body),"source","auto",pair).source
        }
        val enRu=DialogPair("en","ru")
        assertEquals("en",parsed("EN_us","ru-RU",enRu))
        assertEquals("zh",parsed("zh-Hans-CN","RU",DialogPair("zh","ru")))
        assertEquals("sr-Latn",parsed("sr-latn-RS","ru",DialogPair("sr-Latn","ru")))
        assertThrows(ChooseDirection::class.java) { parsed("sr-Latn-RS","ru",DialogPair("sr","ru")) }
        assertThrows(ChooseDirection::class.java) { parsed("en-GB","fr-FR",enRu) }
    }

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

    @Test fun numberedHeadingRestorationWithoutRepeatedTranslation() {
        val source = "公告 5201。图书馆开放。\n\n公告 5202。车站关闭。\n\n公告 5203。公园开放。"
        val plan = requireNotNull(ParagraphTranslation.of(source))
        val a = "Объявление 5201: библиотека открыта."
        val b = "Объявление 5202: станция закрыта."
        val c = "Объявление 5203. Парк открыт."
        assertEquals(listOf(a,b,c).joinToString("\n\n"),plan.contextual(a+"\n"+b+" "+c,"zh","ru"))
        listOf(
            a+" "+c+" "+b,
            a+" "+b.replace("Объявление","Доклад")+" "+c,
            a+" "+b+" "+c+" Ссылка 5202.",
            a.dropLast(1)+" и "+b+" "+c,
            a+" "+b+" Объявление 5203:",
            a+" "+b+" Объявление 5203.5 Парк открыт."
        ).forEach { assertNull(it,plan.contextual(it,"zh","ru")) }
        val ambiguous = requireNotNull(ParagraphTranslation.of(source.replace("车站关闭。","车站5201关闭。")))
        assertNull(ambiguous.contextual(a+" "+b+" "+c,"zh","ru"))
    }

    @Test fun chineseOnlineParagraphAliasesAndUnambiguousStructure() {
        val input=listOf("公共图书馆开放通知","2026年12月22日","周一开放。","请携带证件。","儿童免费。","谢谢。").joinToString("\n\n")
        val translated=listOf("Уведомление библиотеки","22 декабря 2026 года","Открыто в понедельник.","Возьмите документы.","Для детей бесплатно.","Спасибо.")
        for(low in listOf(false,true)) {
            val request=JSONObject(PlanWire.request("test","auto","ru",input,null,reasoningLow=low))
            val prompt=request.getString("instructions")
            assertTrue(prompt.contains("Return exactly 6 translation blocks"))
            assertFalse(prompt.contains("exactly one block"))
            assertTrue(prompt.contains("Use zh as the source language code"))
            assertEquals(input,request.getJSONArray("input").getJSONObject(0).getJSONArray("content").getJSONObject(0).getString("text"))
        }
        fun response(code:String,parts:List<String>):String = event(JSONObject().put("language",code).put("blocks",org.json.JSONArray(parts.map { JSONObject().put("translation",it) })).toString())
        for(code in listOf("zh","zh-CN","zh-Hans","zh-Hant","zh-TW","ZH-SG")) {
            val answer=PlanWire.parse(response(code,translated),input,"auto")
            assertEquals("zh",answer.source)
            assertEquals(translated.joinToString("\n\n"),answer.translations.single())
        }
        assertThrows(PlanException::class.java) { PlanWire.parse(response("zh-CN",translated.dropLast(1)),input,"auto") }
        val long=(1..257).joinToString("\n") { "第${it}行" }
        val big=JSONObject(PlanWire.request("test","auto","ru",long,null)).getString("instructions")
        assertTrue(big.contains("Return exactly one block containing 257"))
        assertFalse(big.contains("Return exactly 257 translation blocks"))
    }

    @Test fun paragraphStructurePreservedByOnlineWire() {
        val text="甲\n\n乙\r\n丙"
        val prompt=JSONObject(PlanWire.request("test","auto","ru",text,null)).getString("instructions")
        assertTrue(prompt.contains("all 3 nonempty source paragraphs"))
        val body="""{"language":"zh","blocks":[{"translation":"Первый"},{"translation":"Второй"},{"translation":"Третий"}]}"""
        assertEquals("Первый\n\nВторой\nТретий",PlanWire.parse(event(body),text,"auto").translations.single())
        val flattened="""{"language":"zh","blocks":[{"translation":"Первый Второй Третий"}]}"""
        assertThrows(PlanException::class.java) { PlanWire.parse(event(flattened),text,"auto") }
        val formatted="""{"language":"zh","blocks":[{"translation":"Первый\nВторой\nТретий"}]}"""
        assertEquals("Первый\n\nВторой\nТретий",PlanWire.parse(event(formatted),text,"auto").translations.single())
        assertNull(ParagraphTranslation.of("A single paragraph. With sentences."))
        val plan=checkNotNull(ParagraphTranslation.of("One\u2029Two\n \n　Three"))
        assertEquals(listOf("One","Two","Three"),plan.parts)
        assertEquals("A\nB\n\nC",plan.join(listOf("A","B","C")))
        assertEquals("A\nB",plan.join(listOf("A","B")))
        val context=checkNotNull(ParagraphTranslation.of("Библиотека открывается в девять утра.\n\nВ воскресенье она не работает.\nБилет стоит 12 долларов."))
        val complete="The library opens at 9 a.m. But it's not open on Sundays. The price of a ticket is 12 dollars."
        assertEquals("The library opens at 9 a.m.\n\nBut it's not open on Sundays.\nThe price of a ticket is 12 dollars.",context.contextual(complete,"ru","en"))
        val merged=checkNotNull(ParagraphTranslation.of("Первый текст. Второе предложение.\n\nОна открыта."))
        val whole="The first text includes the second sentence. It is open."
        assertNull(merged.contextual(whole,"ru","en"))
        assertEquals("The first text includes the second sentence.\n\nIt is open.",merged.align(whole,listOf("The first text. The second sentence.","She is open."),"ru","en"))
        val sensors=checkNotNull(ParagraphTranslation.of("Датчик A измеряет температуру. Его нужно проверять утром.\n\nДатчик B измеряет давление, и его нужно проверять вечером."))
        val flat="Sensor A measures temperature and should be checked in the morning. Sensor B measures pressure. It should be checked in the evening."
        val correct="Sensor A measures temperature and should be checked in the morning.\n\nSensor B measures pressure. It should be checked in the evening."
        assertNull(sensors.contextual(flat,"ru","en"))
        assertNull(sensors.contextual("Sensor A measures temperature and should be checked in the morning. Sensor B measures pressure.\n\nIt should be checked in the evening.","ru","en"))
        assertEquals(correct,sensors.align(flat,listOf("Sensor A measures temperature. It must be checked in the morning.","Sensor B measures pressure and must be checked in the evening."),"ru","en"))
        assertEquals("Sensor A measures temperature. It should be checked in the morning.\n\nSensor B measures pressure and should be checked in the evening.",sensors.contextual("Sensor A measures temperature. It should be checked in the morning. Sensor B measures pressure and should be checked in the evening.","ru","en"))
        val noMarkers=checkNotNull(ParagraphTranslation.of("Первый датчик измеряет температуру. Его нужно проверять утром.\n\nВторой датчик измеряет давление, и его нужно проверять вечером."))
        assertNull(noMarkers.contextual("The first sensor measures temperature and should be checked in the morning. The second sensor measures pressure. It should be checked in the evening.","ru","en"))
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
