package org.openoffline.translator.android

import android.content.Context
import android.graphics.Bitmap
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.math.BigInteger
import java.net.InetAddress
import java.net.ServerSocket
import java.net.URL
import java.security.KeyFactory
import java.security.KeyStore
import java.security.Signature
import java.security.spec.RSAPublicKeySpec
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.net.ssl.HttpsURLConnection

private class PlanStore(context:Context) {
    private val file=AtomicFile(context.noBackupFilesDir.resolve("chatgpt.v1"))
    private val alias=context.packageName+".chatgpt"
    private fun key():SecretKey {
        val store=KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias,null) as? SecretKey)?.let { return it }
        val spec=KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore").apply { init(spec) }.generateKey()
    }

    fun read():JSONObject {
        if(!file.baseFile.exists())return JSONObject().put("host","urn:uuid:"+UUID.randomUUID())
        val raw=file.readFully()
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,raw,0,12))
        return JSONObject(String(cipher.doFinal(raw,12,raw.size-12),Charsets.UTF_8))
    }

    fun save(value:JSONObject) {
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,key())
        require(cipher.iv.size==12)
        val data=cipher.iv+cipher.doFinal(value.toString().toByteArray())
        val out=file.startWrite()
        try { out.write(data);file.finishWrite(out) }
        catch(e:Exception) { file.failWrite(out);throw e }
    }
}

/** All calls except cancellation are serialized on TranslatorState's model worker. */
internal class ChatGPTConnection(context:Context, private val cancelled:()->Boolean) {
    private val store=PlanStore(context)
    @Volatile private var listener:ServerSocket?=null
    @Volatile private var connection:HttpsURLConnection?=null
    private var catalog:String?=null
    private var listed=0L
    private var paused:PlanIssue?=null

    fun connected()=runCatching { store.read().has("grant") }.getOrDefault(false)
    fun resume() { paused=null }
    fun cancel() {
        runCatching { listener?.close() }
        val pending=connection ?: return
        Thread { runCatching { pending.disconnect() } }.start()
    }

    private fun checkActive() { if(cancelled())throw InterruptedException() }

    private fun call(url:String, token:String?=null, form:Map<String,String>?=null, body:String?=null,
                     receive:((ByteArray,Int)->Unit)?=null):String {
        checkActive()
        val http=URL(url).openConnection() as HttpsURLConnection
        connection=http
        try {
            http.instanceFollowRedirects=false
            http.useCaches=false
            http.connectTimeout=10000
            http.readTimeout=30000
            if(token!=null)http.setRequestProperty("Authorization","Bearer "+token)
            if(body!=null || form!=null) {
                val data=(body ?: PlanLogin.form(requireNotNull(form))).toByteArray()
                http.requestMethod="POST"
                http.doOutput=true
                http.setFixedLengthStreamingMode(data.size)
                http.setRequestProperty("Content-Type",if(form!=null)"application/x-www-form-urlencoded" else "application/json")
                if(body!=null)http.setRequestProperty("Accept","text/event-stream")
                checkActive()
                http.outputStream.use { it.write(data) }
            }
            if(form==null)checkActive()
            val status=http.responseCode
            if(status!=200 && form?.get("grant_type")=="refresh_token") {
                val error=http.errorStream?.use { input ->
                    val buf=ByteArray(8192)
                    var n=0
                    while(n<buf.size) {
                        val count=input.read(buf,n,buf.size-n)
                        if(count<=0)break
                        n+=count
                    }
                    String(buf,0,n,Charsets.UTF_8)
                }.orEmpty()
                throw PlanException(PlanIssue.refreshError(status,error))
            }
            if(status==400 && form!=null)throw PlanException(PlanIssue.DENIED)
            if(status!=200)throw PlanException(PlanIssue.fromStatus(status))
            // The response handler keeps only the unfinished line and terminal
            // message. Enforce the full transfer limit even when streaming.
            val output=if(receive==null)ByteArrayOutputStream() else null
            var received=0
            http.inputStream.use { stream ->
                val buffer=ByteArray(8192)
                while(true) {
                    checkActive()
                    val n=stream.read(buffer)
                    if(n<0)break
                    if(receive!=null)checkActive()
                    received+=n
                    if(received>8_000_000)throw PlanException(PlanIssue.TOO_LARGE)
                    output?.write(buffer,0,n)
                    receive?.invoke(buffer,n)
                }
            }
            return output?.toString("UTF-8").orEmpty()
        } catch(e:IOException) { checkActive();throw PlanException(PlanIssue.NETWORK) }
        finally { connection=null;http.disconnect() }
    }

    fun signIn(open:(String)->Unit) {
        val record=store.read()
        require(!record.has("grant"))
        store.save(record)
        val local=ServerSocket(0,4,InetAddress.getByName("127.0.0.1"))
        listener=local
        val attempt=PlanLogin(local.localPort,record.getString("host"),record.optString("client").ifBlank { null })
        try {
            local.use { server ->
                checkActive()
                open(attempt.url)
                val until=System.nanoTime()+TimeUnit.MINUTES.toNanos(4)
                while(true) {
                    checkActive()
                    val ms=TimeUnit.NANOSECONDS.toMillis(until-System.nanoTime())
                    require(ms>0)
                    server.soTimeout=ms.toInt()
                    val result=server.accept().use client@ { socket ->
                        socket.soTimeout=5000
                        val input=socket.getInputStream().buffered()
                        val message=StringBuilder()
                        while(message.length<16384 && !message.endsWith("\r\n\r\n")) {
                            val b=input.read()
                            if(b<0)break
                            message.append(b.toChar())
                        }
                        val lines=message.split("\r\n")
                        val line=lines.first().split(" ")
                        if(line.size!=3 || line[0]!="GET" || !line[1].startsWith("/auth/callback?") ||
                            lines.none { it.equals("Host: 127.0.0.1:"+server.localPort,ignoreCase=true) })return@client null
                        val callback=attempt.redirect+line[1].removePrefix("/auth/callback")
                        val pair=attempt.resolve(callback)
                        val response="HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\nKat translator — OK. Return to Kat."
                        socket.getOutputStream().write(response.toByteArray())
                        pair
                    } ?: continue
                    server.close()
                    record.put("client",result.first)
                    store.save(record)
                    exchange(record,attempt,result.second)
                    catalog=null
                    resume()
                    return
                }
            }
        } finally { listener=null }
    }

    private fun subject(token:String,client:String,nonce:String?,keys:JSONArray):String {
        val parts=token.split('.')
        require(parts.size==3)
        val decoder=Base64.getUrlDecoder()
        val header=JSONObject(String(decoder.decode(parts[0]),Charsets.UTF_8))
        require(header.getString("alg")=="RS256")
        val key=(0 until keys.length()).map { keys.getJSONObject(it) }.first {
            it.optString("kid")==header.getString("kid") && it.optString("kty")=="RSA" &&
                it.optString("use","sig")=="sig" && it.optString("alg","RS256")=="RS256"
        }
        val modulus=decoder.decode(key.getString("n"))
        val exponent=decoder.decode(key.getString("e"))
        require(modulus.size in 256..1024 && exponent.size in 1..8)
        val rsa=KeyFactory.getInstance("RSA").generatePublic(RSAPublicKeySpec(BigInteger(1,modulus),BigInteger(1,exponent)))
        val signature=Signature.getInstance("SHA256withRSA")
        signature.initVerify(rsa)
        signature.update((parts[0]+"."+parts[1]).toByteArray())
        require(signature.verify(decoder.decode(parts[2])))
        val claims=JSONObject(String(decoder.decode(parts[1]),Charsets.UTF_8))
        val aud=claims.optJSONArray("aud") ?: JSONArray().put(claims.getString("aud"))
        val now=System.currentTimeMillis()/1000
        require(claims.getString("iss")==PlanLogin.AUTH && claims.getLong("exp")>now && claims.optLong("nbf")<=now+60)
        require((0 until aud.length()).any { aud.getString(it)==client })
        if(aud.length()>1 || claims.has("azp"))require(claims.getString("azp")==client)
        if(nonce!=null)require(claims.getString("nonce")==nonce)
        return claims.getString("sub").also { require(it.isNotBlank()) }
    }

    private fun exchange(record:JSONObject,attempt:PlanLogin?=null,code:String?=null):JSONObject {
        val client=record.getString("client")
        val old=record.optJSONObject("grant")
        val form=mutableMapOf("client_id" to client,"resource" to PlanLogin.RESOURCE)
        if(attempt!=null) {
            form["grant_type"]="authorization_code"
            form["code"]=requireNotNull(code)
            form["redirect_uri"]=attempt.redirect
            form["code_verifier"]=attempt.verifier
        } else {
            form["grant_type"]="refresh_token"
            form["refresh_token"]=requireNotNull(old).getString("refresh")
        }
        val keys=JSONObject(call(PlanLogin.AUTH+"/.well-known/jwks.json")).getJSONArray("keys")
        val token=JSONObject(call(PlanLogin.AUTH+"/api/accounts/oauth/token",form=form))
        require(token.getString("token_type").equals("bearer",true))
        val scopes=token.optString("scope",old?.optString("scope").orEmpty())
        if(!scopes.split(' ').containsAll(listOf("resource.invoke","chatgpt.tokens.use.direct")))throw PlanException(PlanIssue.PERMISSION)
        if(attempt!=null || token.has("id_token")) {
            val sub=subject(token.getString("id_token"),client,attempt?.nonce,keys)
            require(!record.has("sub") || record.getString("sub")==sub)
            record.put("sub",sub)
        }
        val refresh=token.optString("refresh_token",old?.optString("refresh").orEmpty())
        val duration=token.getLong("expires_in")
        val access=token.getString("access_token")
        require(record.has("sub") && refresh.isNotEmpty() && duration>0 && access.isNotEmpty())
        val grant=JSONObject().put("scope",scopes).put("access",access).put("refresh",refresh)
            .put("expires",System.currentTimeMillis()/1000+duration)
        store.save(record.put("grant",grant))
        return grant
    }

    fun disconnect():Boolean {
        val record=store.read()
        val grant=record.remove("grant") as? JSONObject ?: return true
        store.save(record)
        catalog=null
        resume()
        val values=mapOf("client_id" to record.getString("client"),"token" to grant.getString("refresh"),"token_type_hint" to "refresh_token")
        repeat(2) { attempt ->
            try { call(PlanLogin.AUTH+"/api/accounts/oauth/revoke",form=values);return true }
            catch(e:Exception) { if(attempt==0 && !cancelled())Thread.sleep(1000) }
        }
        return false
    }

    fun translate(text:String?,bitmap:Bitmap?,from:String,to:String,pair:DialogPair?=null,tone:TranslationTone=TranslationTone.NATURAL,
                  fastText:Boolean=false,preview:((String?)->Unit)?=null):PlanAnswer {
        val started=System.nanoTime()
        paused?.let { throw PlanException(it) }
        val record=store.read()
        var grant=record.optJSONObject("grant") ?: throw PlanException(PlanIssue.SIGN_IN)
        try {
            if(grant.getLong("expires")<=System.currentTimeMillis()/1000+60)grant=exchange(record)
            return try {
                perform(text,bitmap,from,to,grant,pair,tone,started,fastText,preview)
            } catch(e:PlanException) {
                if(e.issue!=PlanIssue.SIGN_IN)throw e
                checkActive()
                catalog=null
                val renewed=exchange(record)
                try { perform(text,bitmap,from,to,renewed,pair,tone,started,fastText,preview) }
                catch(retry:PlanException) {
                    if(retry.issue==PlanIssue.SIGN_IN)throw PlanException(PlanIssue.PERMISSION)
                    throw retry
                }
            }
        } catch(e:PlanException) {
            if(e.issue==PlanIssue.SIGN_IN) { record.remove("grant");store.save(record) }
            if(e.issue in listOf(PlanIssue.LIMIT,PlanIssue.SIGN_IN,PlanIssue.PERMISSION))paused=e.issue
            if(e.issue==PlanIssue.UNAVAILABLE)catalog=null
            throw e
        }
    }

    private fun perform(text:String?,bitmap:Bitmap?,from:String,to:String,grant:JSONObject,pair:DialogPair?,tone:TranslationTone,
                        started:Long,fastText:Boolean,preview:((String?)->Unit)?):PlanAnswer {
            val catalogStarted=System.nanoTime()
            val access=grant.getString("access")
            if(catalog==null || System.nanoTime()-listed>TimeUnit.MINUTES.toNanos(5)) {
                catalog=call(PlanLogin.RESOURCE+"/models",access)
                listed=System.nanoTime()
            }
            val catalogSeconds=(System.nanoTime()-catalogStarted)/1e9
            val selected=PlanWire.select(requireNotNull(catalog),bitmap!=null,fastText)
            val jpeg=bitmap?.let {
                val scale=minOf(1f,2048f/maxOf(it.width,it.height))
                val scaled=if(scale==1f)it else Bitmap.createScaledBitmap(it,(it.width*scale).toInt().coerceAtLeast(1),(it.height*scale).toInt().coerceAtLeast(1),true)
                try {
                    ByteArrayOutputStream().use { output ->
                        check(scaled.compress(Bitmap.CompressFormat.JPEG,88,output))
                        output.toByteArray()
                    }
                } finally { if(scaled!==it)scaled.recycle() }
            }
            val request=PlanWire.request(selected.model,from,to,text,jpeg,pair,tone,selected.low)
            val requestStarted=System.nanoTime()
            val preparation=((requestStarted-started)/1e9-catalogSeconds).coerceAtLeast(0.0)
            val response=PlanWire.Response(text,from,pair)
            val timing=PlanStreamTiming(preview.takeIf { text!=null && bitmap==null },response) { (System.nanoTime()-requestStarted)/1e9 }
            call(PlanLogin.RESOURCE+"/responses",access,body=request,receive=timing::receive)
            checkActive()
            val parseStarted=System.nanoTime()
            timing.finish()
            val result=response.finish()
            checkActive()
            return result.copy(networkTiming=PlanNetworkTiming(selected.model,if(selected.low)"low" else null,
                preparation,catalogSeconds,timing.firstTextSeconds,(parseStarted-requestStarted)/1e9,(System.nanoTime()-parseStarted)/1e9,
                timing.completionTail((parseStarted-requestStarted)/1e9)))
    }
}
